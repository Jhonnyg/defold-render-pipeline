-- Run from the checkout root with Lua 5.1 or LuaJIT.
local function word(x)
	return string.char(x%256, math.floor(x/256)%256, math.floor(x/65536)%256, math.floor(x/16777216)%256)
end

-- One receiver and an optional transport-only source. A large surface
-- hash forces the graph across a block boundary.
local function fixture(prebound, mask, change, vertices, directional, transport)
	vertices = prebound and 0 or vertices or 1
	local n = transport and 2 or 1
	local taps = 34 + 144*n
	local lookup = taps + 5
	local records = prebound and lookup or lookup + 2
	local surface = records + 3*vertices
	local lighting = surface + 6 + 10*n + mask
	local base = lighting + 1 + 43*n
	local words = base + (directional and 64*n or 0)
	local fields = {
		[0] = 0x33305453, [1] = n, [2] = 1, [3] = directional and base or 0, [4] = 1, [5] = 32, [6] = 34,
		[10] = taps, [11] = 34+128*n, [12] = taps+4, [16] = lookup, [17] = records,
		[19] = prebound and 42 or 0x3f800000, [23] = 0xc2800000, [26] = 0x41200000,
		[27] = vertices, [28] = surface, [29] = mask, [30] = transport and 2 or 1, [31] = lighting,
		[32] = n-1, [33] = n, [taps] = 0xffff0000, [surface+3] = 0x3f800000,
		[surface+5+mask] = n, [lighting] = 0x40c00000,
	}
	if transport then fields[surface+7+mask] = 1 end
	if not prebound then fields[lookup+1] = vertices end
	for k, v in pairs(change or {}) do fields[k] = v end
	local graph = {}
	for i = 0, words - 1 do graph[#graph + 1] = word(fields[i] or 0) end
	local samples = string.rep("s", 104*4*n)
	graph = table.concat(graph)
	local raw = (directional and "DGI5" or "DGI4") .. word(words) .. word(104*n) .. word(1) .. graph .. samples
	local data = "DGZ1" .. word(#raw)
	for pos = 1, #raw, 262144 do
		local block = raw:sub(pos, pos + 262143)
		data = data .. word(#block) .. block
	end
	return data, graph, samples
end

local resource, fail_at, fail_update, allocations
local live = {}
local probes
sys = { load_resource = function(path)
	if path == "/test.rpb" then return probes end
	return resource
end }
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

local function verify(prebound, mask, directional, transport)
	local n = transport and 2 or 1
	local bytes, graph, samples = fixture(prebound, mask, nil, nil, directional, transport)
	resource, allocations = bytes, 0
	local data = reader.load(path)
	assert(data.directions == (directional == true))
	assert(data.n == n and data.receivers == 1 and data.groups == 1 and data.rows == 1)
	assert(data.binding_tag == (prebound and 42 or 0))
	assert(data.shadow_scale == 1/256 and not data.edge_hints)
	assert(live[data.buffers[6]].data == graph and live[data.buffers[7]].data == samples)
	local scratch = 16*(5*n + 2 + 8*29)
	local compact = 4*(n + 2)
	assert(live[data.buffers[8]].size == scratch and live[data.buffers[9]].size == compact)
	assert(not data.snapshot_bytes and live[data.buffers[9]].data == string.rep("\0", 8))
	assert(data.bytes == #graph + #samples + scratch + compact)
	reader.release(data)
	reader.release(data)
	assert(not next(live))
end
verify(true, 0)
verify(false, 65535)
verify(true, 0, true)
verify(false, 65535, true)
verify(true, 0, false, true)
verify(false, 0, true, true)

-- Count the occupied prefix of every row, including transport-only
-- rows and subnormal weights. Exclude the following high-bit table.
do
	local selection = require("drp.features.gi.selection")
	assert(selection.threshold("") == 0.0001 and selection.threshold("1") == 0.01)
	assert(selection.threshold("-1") == 0 and selection.threshold("1e-50") == 0)
	assert(selection.threshold("0") == 0 and selection.threshold("0.001") == 0.001)
	resource = fixture(true, 0, {
		[34] = 0x00010000, [35] = 0x38000000,
		[162] = 0x3c000000, [290] = 0xffffffff,
	}, nil, false, true)
	local data = reader.load(path, nil, nil, false, false, true, true)
	assert(data.link_slots == 3)
	-- Three links share two words even if the group size is odd.
	assert(selection.bytes(data, false) == 4*(2+2+2+2+8*3))
	assert(selection.bytes(data, true) == 4*(2+2+2+2+12*3))
	reader.release(data)
	-- Never underestimate the space needed by a non-canonical row.
	for _, tail in ipairs({ 0x0000ffff, 0x00010000, 0x3c000000 }) do
		resource = fixture(true, 0, { [34] = 0x38000000, [161] = tail })
		data = reader.load(path, nil, nil, false, false, true, true)
		assert(data.link_slots == 128)
		reader.release(data)
	end
	resource = fixture(true, 0)
	data = reader.load(path, nil, nil, false, false, true, true)
	assert(data.link_slots == 0 and selection.bytes(data, false) == 4*(2+2+1+8*2))
	reader.release(data)
	data = reader.load(path, nil, nil, false, false, true)
	assert(data.link_slots == nil)
	reader.release(data)
end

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
reject(fixture(false, 0, { [30] = 2, [4] = 0 }), "receiver range")
reject(fixture(false, 0, { [30] = 2 }), "receiver range")
reject(fixture(false, 0, { [4] = 2 }), "receiver range")
reject(fixture(false, 0, { [30] = 3 }), "receiver range")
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
reject(fixture(false, 0, { [3] = 1 }), "lighting section")
reject(fixture(false, 0, { [3] = 1 }, nil, true), "link directions")
reject(fixture(false, 0, { [3] = 248 }):gsub("DGI4", "DGI5"), "link directions")
reject(good, "128-lane", { max_compute_workgroup_invocations = 64 })
reject(good, "shared memory", { max_compute_shared_memory_size = 4096 })
reject(good, "device storage", { max_storage_buffer_range = 64 })
for i = 1, 4 do
	fail_at = i
	reject(good, "allocation failed")
end
fail_at = nil
fail_update = 4
reject(good, "compaction init failed")
fail_update = 2
reject(good, "upload failed")
fail_update = nil
-- The optional light snapshot sits beyond every legal compaction id.
for _, limit in ipairs({ 4112, 4111 }) do
	resource, allocations = good, 0
	local data = reader.load(path, { max_storage_buffer_range = limit }, nil, false, false, true)
	local extra = limit == 4112 and 4100 or 0
	assert((data.snapshot_bytes or 0) == extra)
	local buffer = live[data.buffers[9]]
	assert(buffer.size == 12 + extra and buffer.data == string.rep("\0", 8))
	reader.release(data)
	assert(not next(live))
end
-- Optional reflection data follows both kinds of graph. The original
-- receiver stream must keep its offset even for a multi-block graph.
local header = "RPB1" .. word(1) .. word(64) .. word(3)
local capture = header .. string.rep("x", 4*(384 + 16 + 3*6*66*66*2))
for _, directional in ipairs({false, true}) do
	local bytes, graph, samples = fixture(false, 65535, nil, nil, directional)
	resource, allocations, probes = bytes, 0, capture
	local data = reader.load(path, {}, "/test.rpb")
	assert(data.probes == 1 and live[data.buffers[6]].data == graph .. capture)
	assert(live[data.buffers[7]].data == samples)
	reader.release(data)
	assert(not next(live))
end
local function reject_probe(bytes, text, limit)
	resource, allocations, probes = good, 0, bytes
	local ok, err = pcall(reader.load, path, {max_storage_buffer_range=limit}, "/test.rpb")
	assert(not ok and tostring(err):find(text, 1, true) and not next(live))
end
reject_probe(nil, "missing reflection probes")
reject_probe("?", "invalid reflection probe header")
reject_probe(header, "invalid reflection probe length")
reject_probe("RPB1" .. word(9) .. word(64) .. word(3), "unsupported reflection probe layout")
reject_probe(capture, "reflection probes exceed device buffer limit", #capture)

-- RPL1 indices are tied to the exact bake. A tiny graph needs extra
-- output scratch, whereas larger graphs reuse the glossy array as-is.
resource, allocations, probes = good, 0, nil
local plain = reader.load(path)
local tag, scratch, plain_bytes = plain.bake_tag, live[plain.buffers[8]].size, plain.bytes
reader.release(plain)
-- Diffuse-only startup skips the two reflection vectors per patch.
-- Growing the buffer must be atomic, including when allocation fails.
allocations = 0
local deferred = reader.load(path, nil, nil, true)
local old = deferred.buffers[8]
assert(live[old].size == scratch-32 and deferred.bytes == plain_bytes-32)
local create = package.loaded["drp.internal.native"].create_storage_buffer
package.loaded["drp.internal.native"].create_storage_buffer = function() error("native failure") end
local ok, reason = reader.enable_reflections(deferred)
assert(not ok and reason:find("native failure") and live[old])
package.loaded["drp.internal.native"].create_storage_buffer = create
fail_at = 5
assert(not reader.enable_reflections(deferred))
assert(deferred.buffers[8] == old and live[old] and deferred.deferred_scratch == scratch)
fail_at = nil
assert(reader.enable_reflections(deferred))
assert(not live[old] and live[deferred.buffers[8]].size == scratch and deferred.bytes == plain_bytes)
assert(reader.enable_reflections(deferred) and allocations == 6)
reader.release(deferred)
assert(not next(live))

local texels = 3*6*18*18
local indices = string.rep("\255", 4*(384 + 16 + texels*32))
local relight_header = "RPL1" .. word(1) .. word(16)
reject_probe(relight_header .. word(tag+1) .. indices, "different GI bake")
reject_probe(relight_header .. word(tag), "invalid reflection probe length")
reject_probe("RPL1" .. word(1) .. word(64) .. word(tag), "unsupported reflection probe layout")
probes = relight_header .. word(tag) .. indices
local relit = reader.load(path, {}, "/test.rpb")
assert(relit.probe_texels == texels and relit.probes == 1 and not relit.probe_has_sky)
local extra = 16*(texels-1)
assert(live[relit.buffers[8]].size == scratch + extra)
assert(relit.bytes == plain_bytes + extra + #probes)
reader.release(relit)
assert(not next(live))

-- RPL2 reserves a byte per filtered texel for the number of escaped rays.
-- The old geometry limit, patch offsets and scratch allocation stay intact.
local sky_header = "RPL2" .. word(1) .. word(16) .. word(tag) .. indices
local counts = string.rep(string.char(0, 1, 32, 64), texels / 4)
reject_probe(sky_header, "invalid reflection probe length")
reject_probe(sky_header .. counts .. "?", "invalid reflection probe length")
reject_probe(sky_header .. counts:sub(2) .. string.char(65), "invalid reflection sky count")
reject_probe("RPL2" .. word(1) .. word(16) .. word(tag+1) .. indices .. counts, "different GI bake")
probes = sky_header .. counts
relit = reader.load(path, {}, "/test.rpb")
assert(relit.probe_texels == texels and relit.probe_has_sky and relit.bytes == plain_bytes + extra + #probes)
assert(not relit.probe_emission)
assert(live[relit.buffers[6]].data:sub(-#probes) == probes)
reader.release(relit)
assert(not next(live))

-- Only sky counts are limited to 64. Every bit pattern in the RPL3 color tail is valid.
local glow_header = "RPL3" .. sky_header:sub(5)
local colors = string.rep("\255", 4*texels)
reject_probe(glow_header .. counts .. colors:sub(2), "invalid reflection probe length")
reject_probe(glow_header .. counts .. colors .. "?", "invalid reflection probe length")
reject_probe(glow_header .. counts:sub(2) .. string.char(65) .. colors, "invalid reflection sky count")
probes = glow_header .. counts .. colors
relit = reader.load(path, {}, "/test.rpb")
assert(relit.probe_texels == texels and relit.probe_has_sky and relit.probe_emission)
assert(live[relit.buffers[6]].data:sub(-#probes) == probes)
assert(live[relit.buffers[8]].size == scratch + 16*(2*texels-1))
assert(relit.bytes == plain_bytes + 16*(2*texels-1) + #probes)
reader.release(relit)
assert(not next(live))

-- RPL4 has a guarded depth cube per probe. The emitter flag controls
-- both the optional color and direction fields and the second scratch array.
local depth_header = "RPL4" .. sky_header:sub(5) .. counts
local distance = string.rep("\255", 4*6*18*18)
local sources = string.rep("\128", 8*texels/3)
reject_probe(depth_header, "invalid reflection probe length")
reject_probe(depth_header .. word(2) .. distance, "invalid reflection depth flags")
reject_probe(depth_header .. word(0) .. distance:sub(2), "invalid reflection probe length")
reject_probe(depth_header .. word(0) .. distance .. colors, "invalid reflection probe length")
reject_probe(depth_header .. word(1) .. distance .. colors .. sources:sub(2), "invalid reflection probe length")
reject_probe(depth_header .. word(1) .. distance .. colors .. sources .. "?", "invalid reflection probe length")
reject_probe(depth_header:sub(1,-2) .. "\65" .. word(0) .. distance, "invalid reflection sky count")
for _, glow in ipairs({false, true}) do
	probes = depth_header .. word(glow and 1 or 0) .. distance .. (glow and colors .. sources or "")
	relit = reader.load(path, {}, "/test.rpb")
	assert(relit.probe_texels == texels and relit.probe_has_sky and relit.probe_depth)
	assert(relit.probe_emission == glow and live[relit.buffers[6]].data:sub(-#probes) == probes)
	local extra_depth = 16*((glow and 2 or 1)*texels-1)
	assert(live[relit.buffers[8]].size == scratch + extra_depth)
	assert(relit.bytes == plain_bytes + extra_depth + #probes)
	reader.release(relit)
	assert(not next(live))
end

-- Two identical boxes should share equally. Use exact evaluation on
-- uncovered borders, triple overlaps, invalid metadata and tight budgets.
do
	local function boxes(n, fade)
		local meta = word(0):rep(3)..word(2)..word(0):rep(7)..word(0x3f800000)
			..word(0)..word(0x3f800000)..word(fade):rep(2)
		local record = meta .. word(0):rep(texels*32)
		return "RPL4"..word(n)..word(16)..word(tag)..word(0):rep(384)..record:rep(n)
			..counts:rep(n)..word(0)..distance:rep(n)
	end
	probes = boxes(2, 0x3e800000)
	local selected = reader.load(path, nil, "/test.rpb", false, true)
	assert(selected.selection_offset == #probes/4 and selected.selection_cells == 126*126)
	local grid = live[selected.buffers[6]].data:sub(-selected.selection_words*4)
	assert(#grid == 16+128*128*8 and grid:sub(17,24) == word(0):rep(2))
	local middle = 17 + 8*(64*128+64)
	assert(grid:sub(middle,middle+7) == word(513)..string.rep(string.char(128),4))
	reader.release(selected)
	for _, test in ipairs({{probes,#probes+4096}, {boxes(3,0x3e800000)}, {boxes(1,0x7f800000)}}) do
		probes = test[1]
		local fallback = reader.load(path, {max_storage_buffer_range=test[2]}, "/test.rpb", false, true)
		assert(not fallback.selection_offset and fallback.probe_depth)
		reader.release(fallback)
	end
	assert(not next(live))
end

-- The RPL5 envelope is CPU metadata. Preserve the RPL4 GPU payload.
local original = depth_header .. word(0) .. distance
local box = word(4294967232) .. word(0) .. word(0) .. word(64) .. word(0) .. word(0)
reject_probe("RPL5" .. word(257) .. original, "invalid reflection receiver count")
reject_probe("RPL5" .. word(1) .. original:sub(1,16), "invalid reflection receiver count")
reject_probe("RPL5" .. word(0) .. capture, "invalid reflection receiver payload")
reject_probe("RPL5" .. word(1) .. word(65) .. box:sub(5) .. original, "invalid reflection receiver bounds")
for i = 0, 1 do
	probes = "RPL5" .. word(i) .. box:rep(i) .. original
	relit = reader.load(path, {}, "/test.rpb")
	assert(#relit.glossy_bounds == i and live[relit.buffers[6]].data:sub(-#original) == original)
	if i == 1 then
		assert(relit.glossy_bounds[1][1] == -1 and relit.glossy_bounds[1][4] == 1)
	end
	reader.release(relit)
	assert(not next(live))
end

-- RPL6 preserves the base addresses and appends two polished levels.
-- Only the three original levels cache separate emitter colors in scratch.
do
	local header = "RPL6" .. word(0) .. depth_header
	reject_probe(header .. word(0) .. distance, "invalid polished probe size")
	reject_probe(header .. word(48*256) .. distance, "invalid polished probe size")
	reject_probe(header .. word(32*256+2) .. distance, "invalid reflection depth flags")
	reject_probe("RPL5" .. word(0) .. depth_header .. word(32*256) .. distance, "invalid reflection depth flags")
	for _, size in ipairs({32, 64}) do
		local sharp = 12*(size+2)^2
		for _, glow in ipairs({false, true}) do
			local body = header .. word(size*256 + (glow and 1 or 0)) .. distance
				.. (glow and colors .. sources or "") .. string.rep(string.char(255), sharp*128)
			local radiance = glow and string.rep(string.char(0), sharp*4) or ""
			local sky = string.rep(string.char(64), sharp)
			reject_probe(body .. sky .. radiance .. "?", "invalid reflection probe length")
			reject_probe(body .. sky:sub(2) .. radiance, "invalid reflection probe length")
			reject_probe(body .. sky:sub(2) .. string.char(65) .. radiance, "invalid reflection sky count")
			probes = body .. sky .. radiance
			relit = reader.load(path, {}, "/test.rpb")
			assert(relit.probe_texels == texels+sharp and relit.probe_emission == glow)
			local extra_bytes = 16*((glow and 2 or 1)*texels+sharp-1)
			assert(live[relit.buffers[8]].size == scratch + extra_bytes)
			assert(relit.bytes == plain_bytes + extra_bytes + #probes - 8)
			reader.release(relit)
			assert(not next(live))
		end
	end
end

-- RPL7 replaces the dense polished rows with bounded, weighted lists.
do
	local n = 12*34*34
	local header = "RPL7" .. word(0) .. depth_header
	local flags = 32*256+2
	local sky = string.rep(string.char(0), n)
	local ref = word(64*65536)
	local body = header .. word(flags) .. distance .. sky
	reject_probe(header .. word(flags-2) .. distance, "invalid reflection depth flags")
	reject_probe("RPL6" .. word(0) .. depth_header .. word(flags) .. distance, "invalid reflection depth flags")
	reject_probe(body .. word(0):rep(n), "invalid reflection probe length")
	reject_probe(body .. word(1):rep(n+1) .. ref, "invalid reflection hit range")
	reject_probe(body .. word(0) .. word(1) .. word(0):rep(n-1), "invalid reflection hit range")
	reject_probe(body .. word(0):rep(n) .. word(65) .. ref:rep(65), "invalid reflection hit range")
	reject_probe(body .. word(0):rep(n) .. word(1), "invalid reflection probe length")
	reject_probe(body .. word(0):rep(n+1) .. ref, "invalid reflection probe length")
	reject_probe(body:sub(1,-2) .. string.char(65) .. word(0):rep(n+1), "invalid reflection sky count")
	for _, glow in ipairs({false, true}) do
		probes = header .. word(flags+(glow and 1 or 0)) .. distance .. (glow and colors .. sources or "")
			.. sky .. (glow and word(0):rep(n) or "") .. word(0) .. word(1):rep(n) .. ref
		relit = reader.load(path, {}, "/test.rpb")
		assert(relit.probe_texels == texels+n and relit.polished_side == 32 and relit.probe_emission == glow)
		assert(relit.bytes == plain_bytes + 16*((glow and 2 or 1)*texels+n-1) + #probes - 8)
		reader.release(relit)
		assert(not next(live))
	end
end

-- RPL8 can omit the sharpest lobe or both lobes independently per probe.
do
	local n = 6*34*34
	local flags = 32*256+2
	local function adaptive(mask)
		return "RPL8" .. word(0) .. depth_header .. word(flags+mask*65536) .. distance
	end
	for _, mask in ipairs({0, 1, 4}) do
		reject_probe(adaptive(mask), "invalid polished level mask")
	end
	reject_probe("RPL7" .. adaptive(2):sub(5), "invalid polished level mask")
	reject_probe(adaptive(2) .. word(0):rep(n), "invalid reflection probe length")
	local record = word(0):rep(16+texels*32)
	local function mixed(mask)
		return "RPL8"..word(0).."RPL4"..word(3)..word(16)..word(tag)..word(0):rep(384)
			..record:rep(3)..counts:rep(3)..word(flags+mask*65536)..distance:rep(3)
			..string.rep(string.char(0), 3*n)..word(0):rep(3*n+1)
	end
	probes = mixed(2+16*3)
	relit = reader.load(path, {}, "/test.rpb")
	assert(relit.probe_texels == 3*(texels+n) and relit.polished_levels == 3)
	local offsets = relit.polished_offsets
	assert(offsets[0] == 0 and offsets[1] == n and offsets[2] == n and offsets[3] == 3*n)
	reader.release(relit)
	assert(not next(live))
end

local split = fixture(false, 65535)
zlib.inflate = function(bytes)
	if #bytes == 262144 then return bytes end
	return nil
end
reject(split, "inflate")
zlib.inflate = function(bytes) return bytes:sub(2) end
reject(good, "block size")
-- A two-cell volume for one surface patch. Validate both layouts before
-- any device allocation and release partial uploads on out-of-memory.
local volume = require("drp.features.gi.volume")
local function field(directional)
	local header = word(2):rep(3)..word(1)..word(0):rep(3)..word(0x3f800000)
	local site = word(0)..word(1)..word(0):rep(31)..word(0xffffffff):rep(96)
	local patches = directional and word(0):rep(17) or ""
	return header..site:rep(8)..patches.."DGV1"..word(directional and 1 or 0)..word(42)
end
local function mutate(bytes, index, value)
	return bytes:sub(1,4*index)..word(value)..bytes:sub(5+4*index)
end
local function check(bytes, expected, limit, fail)
	resource, allocations, fail_at, fail_update = bytes, 0, fail, nil
	local data = {n=1, buffers={}, bake_tag=42, bytes=64}
	local ok, err = pcall(volume.load, data, "/field.dgv", {max_storage_buffer_range=limit})
	if expected then
		assert(ok, err)
		assert(data.sites == 8 and data.directional == (expected == "sky"))
		assert(data.bytes == 64+#bytes+640 and live[data.buffers[11]].size == 640)
	else
		assert(not ok and (fail or allocations == 0))
	end
	reader.release(data)
	assert(not next(live))
end
local standard, sky = field(false), field(true)
check(standard, "fixed")
check(sky, "sky")
check(standard:sub(1,-2))
check(standard, nil, #standard-1)
check(standard, nil, nil, 2)
for i = 0, 2 do check(mutate(standard, i, 1)) end
for _, pair in ipairs({
	{3,2}, {4,0x7f800000}, {6,0xffc00001}, {7,0}, {7,0xbf800000},
	{8,1}, {9,2}, {10,8}, {11,0x7fc00000}, {14,0xbf800000}, {41,1},
	{8+129*8-1,2}, {#standard/4-3,0}, {#standard/4-2,1}, {#standard/4-1,43},
}) do check(mutate(standard, pair[1], pair[2])) end
check(mutate(sky, 8+129*8+8, 17*0x1000000))
print("gi_package_spec: PASS")
