-- Run from the checkout root with Lua 5.1 or LuaJIT.
local function word(x)
	return string.char(x%256, math.floor(x/256)%256, math.floor(x/65536)%256, math.floor(x/16777216)%256)
end

-- One patch with one binding row. A large surface hash optionally forces
-- the graph across a block boundary, with the samples in the final block.
local function fixture(prebound, mask, change, vertices)
	vertices = prebound and 0 or vertices or 1
	local surface = prebound and 183 or 185 + 3*vertices
	local lighting = surface + 16 + mask
	local words = lighting + 44
	local fields = {
		[0] = 0x33305453, [1] = 1, [2] = 1, [4] = 1, [5] = 32, [6] = 34,
		[10] = 178, [11] = 162, [12] = 182, [16] = 183, [17] = prebound and 183 or 185,
		[19] = prebound and 42 or 0x3f800000, [23] = 0xc2800000, [26] = 0x41200000,
		[27] = vertices, [28] = surface, [29] = mask, [30] = 1, [31] = lighting,
		[33] = 1, [178] = 0xffff0000, [surface+3] = 0x3f800000,
		[surface+5+mask] = 1, [lighting] = 0x40c00000,
	}
	if not prebound then fields[184] = vertices end
	for k, v in pairs(change or {}) do fields[k] = v end
	local graph = {}
	for i = 0, words - 1 do graph[#graph + 1] = word(fields[i] or 0) end
	local samples = string.rep("s", 104*4)
	graph = table.concat(graph)
	local raw = "DGI4" .. word(words) .. word(104) .. word(1) .. graph .. samples
	local data = "DGZ1" .. word(#raw)
	for pos = 1, #raw, 262144 do
		local block = raw:sub(pos, pos + 262143)
		data = data .. word(#block) .. block
	end
	return data, graph, samples
end

local resource, fail_at, fail_update, allocations
local live = {}
sys = { load_resource = function() return resource end }
zlib = { inflate = function(bytes) return bytes end }
package.loaded["drp.internal.native"] = {
	create_storage_buffer = function(bytes)
		allocations = allocations + 1
		if fail_at == allocations then return nil, "allocation failed" end
		live[allocations] = { size = bytes, data = "" }
		return allocations
	end,
	update_storage_buffer = function(id, offset, part)
		if fail_update == id then return false end
		local buffer = assert(live[id])
		assert(#buffer.data == offset and #part > 0 and #part <= 262144)
		buffer.data = buffer.data .. part
		assert(#buffer.data <= buffer.size)
		return true
	end,
	unbind_storage_buffer = function(id) assert(live[id]).unbound = true end,
	delete_storage_buffer = function(id)
		assert(live[id].unbound)
		live[id] = nil
	end,
}
local reader = require("drp.features.gi.package")
local path = "/test.giz"

local function verify(prebound, mask)
	local bytes, graph, samples = fixture(prebound, mask)
	resource, allocations = bytes, 0
	local data = reader.load(path)
	assert(data.n == 1 and data.groups == 1 and data.rows == 1)
	assert(data.binding_tag == (prebound and 42 or 0))
	assert(data.shadow_scale == 1/256 and not data.edge_hints)
	assert(live[data.buffers[6]].data == graph and live[data.buffers[7]].data == samples)
	local scratch = 80 + 8*28*16
	assert(live[data.buffers[8]].size == scratch and live[data.buffers[9]].size == 8)
	assert(data.bytes == #graph + #samples + scratch + 8)
	reader.release(data)
	reader.release(data)
	assert(not next(live))
end
verify(true, 0)
verify(false, 65535)

-- Only bytes 128..254 describe edge lengths. A prebound mesh has no
-- vertex records, even if a surface word happens to carry this byte.
for _, hint in ipairs({ 0, 1, 127, 128, 223, 254, 255 }) do
	resource = fixture(false, 0, { [187] = hint * 0x1000000 + 0x7fffff })
	local data = reader.load(path)
	assert(data.edge_hints == (hint >= 128 and hint < 255))
	reader.release(data)
end

-- The normal of the last record lands just inside the next DGZ1 block.
-- A tag in the position word must never be treated as an edge length.
local count = 21783
local last = 185 + 3*(count - 1)
for _, hint in ipairs({ 0, 223 }) do
	resource = fixture(false, 0, { [last] = 0xdf000000, [last+2] = hint * 0x1000000 }, count)
	local data = reader.load(path)
	assert(data.edge_hints == (hint == 223))
	reader.release(data)
end

local function reject(bytes, reason, limits)
	resource, allocations = bytes, 0
	local ok, err = pcall(reader.load, path, limits)
	assert(not ok and err:find(path, 1, true) and err:find(reason, 1, true), tostring(err))
	assert(not next(live), "failed load left GPU buffers allocated")
end
local good = fixture(false, 0)
reject(nil, "custom_resources")
reject("DGI1", "DGZ1")
reject("DGZ1", "truncated")
reject(good:sub(1, -2), "block length")
reject(good .. "?", "unexpected")
reject(good:gsub("DGI4", "DGI3"), "version")
reject(fixture(false, 0, { [1] = 65536 }), "graph")
reject(fixture(false, 0, { [11] = 100 }), "offsets")
reject(fixture(false, 0, { [33] = 2 }), "source group")
reject(fixture(false, 0, { [23] = 0x7f800000 }), "shadow bounds")
reject(fixture(false, 0, { [184] = 2 }), "bucket bounds")
reject(fixture(false, 0, { [31] = 200 }), "lighting section")
reject(fixture(true, 0, { [19] = 0 }), "mesh binding")
reject(good, "128-lane", { max_compute_workgroup_invocations = 64 })
reject(good, "shared memory", { max_compute_shared_memory_size = 4096 })
reject(good, "device storage", { max_storage_buffer_range = 64 })
for i = 1, 4 do
	fail_at = i
	reject(good, "allocation failed")
end
fail_at = nil
fail_update = 2
reject(good, "upload failed")
fail_update = nil
local split = fixture(false, 65535)
zlib.inflate = function(bytes)
	if #bytes == 262144 then return bytes end
	return nil
end
reject(split, "inflate")
zlib.inflate = function(bytes) return bytes:sub(2) end
reject(good, "block size")
print("gi_package_spec: PASS")
