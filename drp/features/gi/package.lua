-- Native Lightbaker packages contain little-endian DGI4 data in independently
-- compressed DGZ1 blocks. Keep only the most recently decoded block in Lua.
local layout = require("drp.features.gi.config")
local native = require("drp.internal.native")
local M = {}
local BLOCK = 256 * 1024

local function u32(bytes, pos)
	local a, b, c, d = string.byte(bytes, pos, pos + 3)
	assert(d, "truncated GI package")
	return a + 256*b + 65536*c + 16777216*d
end

local function blocks(bytes)
	assert(bytes:sub(1, 4) == "DGZ1", "expected a native DGZ1 bake")
	local size = u32(bytes, 5)
	assert(size >= 16, "missing GI header")
	-- Combine compressed block lengths and their zlib checksums. A new
	-- bake with the same patch count must not reuse an old volume.
	local tag = size
	local starts, pos = {}, 9
	for i = 1, math.ceil(size / BLOCK) do
		local count = u32(bytes, pos)
		assert(count >= 4 and count <= BLOCK + 1024 and pos + 3 + count <= #bytes, "invalid GI block length")
		starts[i] = pos + 4
		tag = (tag*65599 + count + u32(bytes, pos + count)) % 4294967296
		pos = pos + 4 + count
	end
	assert(pos == #bytes + 1, "unexpected GI package data")

	local cached, data
	return size, tag, function(offset)
		local index = math.floor(offset / BLOCK) + 1
		if index ~= cached then
			local first = assert(starts[index], "invalid GI block offset")
			local last = first + u32(bytes, first - 4) - 1
			data = assert(zlib.inflate(bytes:sub(first, last)), "cannot inflate GI block")
			assert(#data == math.min(BLOCK, size - (index - 1)*BLOCK), "incorrect GI block size")
			cached = index
			-- Large temporary strings can otherwise accumulate through the
			-- entire upload. Give the incremental collector time between batches.
			if index % 8 == 0 then collectgarbage("step", BLOCK / 1024) end
		end
		return data, offset % BLOCK
	end
end

-- Bounds are float32 center and radius. Shadow vertices compute light space
-- themselves, but GPU culling still uses the render projection. A power of
-- two above twice the largest magnitude covers abs(center) + radius.
local function shadow_scale(graph)
	local exponent = 127
	for i = 23, 26 do
		exponent = math.max(exponent, math.floor(graph(i) / 8388608) % 256)
	end
	assert(exponent < 253 and graph(26) > 0 and graph(26) < 0x80000000, "invalid GI shadow bounds")
	return 2 ^ (127 - exponent - 2)
end

local function check_index(graph, first, last, count)
	assert(graph(first) == 0 and graph(last) == count, "invalid GI bucket bounds")
	local previous = 0
	for i = first + 1, last do
		local offset = graph(i)
		assert(offset >= previous and offset <= count, "invalid GI bucket offset")
		previous = offset
	end
end

-- Only hashed bindings carry edge lengths. Stop at the first tagged normal
-- so older DGI4 bakes can keep the smaller full-quality shaders.
local function has_edge_hints(read, records, vertices)
	local offset = 16 + 4*records + 11
	local last = offset + 12*(vertices - 1)
	while offset <= last do
		local block, start = read(offset)
		local stop = math.min(#block, start + 1 + last - offset)
		for i = start + 1, stop, 12 do
			local hint = string.byte(block, i)
			if hint >= 128 and hint < 255 then return true end
		end
		offset = offset + 12 * math.ceil((stop - start) / 12)
	end
	return false
end

local function validate(data, size, read, limits)
	local header = read(0)
	assert(header:sub(1, 4) == "DGI4", "unsupported GI version (expected DGI4)")
	local words, samples, rows = u32(header, 5), u32(header, 9), u32(header, 13)
	assert(words >= 32 and size == 16 + 4*(words + samples), "invalid GI package size")
	local function graph(index)
		assert(index < words, "invalid GI graph offset")
		local block, offset = read(16 + 4*index)
		return u32(block, offset + 1)
	end

	local n, groups = graph(1), graph(2)
	assert(graph(0) == 0x33305453 and n > 0 and n <= 65535 and groups > 0 and groups <= 1048576 and
		rows > 0 and rows <= 65536 and graph(3) == 0 and graph(4) == n and graph(30) == 1 and
		samples == n*104, "unsupported GI graph")
	-- Scratch holds the sources, 128-source reductions, group means, then
	-- one indirect and one fixed direct result per patch, followed by proxy lobes.
	local scratch = 16*(3*n + math.ceil(n / 128) + groups + layout.max_proxies * layout.vectors_per_proxy)
	local limit = limits.max_storage_buffer_range
	assert(not limit or limit == 0 or math.max(words*4, samples*4, scratch) <= limit,
		"GI data exceeds the device storage buffer limit")
	data.n, data.groups, data.rows = n, groups, rows
	-- The compaction pass emits a count followed by at most one id per patch.
	data.bytes = (words + samples)*4 + scratch + 4*(n + 1)
	data.shadow_scale = shadow_scale(graph)

	-- Each patch has 128 packed links with four extra bits per group id.
	local links = 32 + groups*2
	local taps = links + n*144
	local lookup = taps + rows*4 + groups
	assert(graph(5) == 32 and graph(6) == links and graph(11) == links + n*128 and
		graph(10) == taps and graph(12) == taps + 4*rows and graph(16) == lookup, "invalid GI offsets")
	for i = 32, links - 1, 2 do
		local first, last = graph(i), graph(i + 1)
		assert(first <= last and last <= n, "invalid GI source group")
	end

	local vertices = graph(27)
	local surface = lookup
	data.binding_tag, data.edge_hints = 0, false
	if vertices == 0 then
		-- Prebound meshes carry the one-based row and bake tag in UV1.
		data.binding_tag = graph(19)
		assert(graph(17) == lookup and graph(18) == 0 and data.binding_tag > 0 and
			data.binding_tag <= 4194304, "invalid GI mesh binding")
	else
		local records = lookup + graph(18) + 2
		surface = records + 3*vertices
		assert(graph(17) == records and surface < words, "invalid GI vertex index")
		check_index(graph, lookup, records - 1, vertices)
		data.edge_hints = has_edge_hints(read, records, vertices)
	end

	local offsets = surface + 4
	local ids = offsets + graph(29) + 2
	local lighting = ids + n*10
	assert(graph(28) == surface and graph(31) == lighting and lighting + 1 + n*43 == words,
		"invalid GI surface or lighting section")
	check_index(graph, offsets, ids - 1, n)
	assert(graph(lighting) >= 0x3a83126f and graph(lighting) <= 0x461c4000, "invalid GI contact range")
	return words*4, samples*4, scratch
end

local function allocate(data, slot, length, usage)
	local handle, err = native.create_storage_buffer(length, usage)
	assert(handle, err or ("cannot allocate GI buffer " .. slot))
	data.buffers[slot] = handle
	return handle
end

local function upload(data, slot, length, read, offset)
	local handle = allocate(data, slot, length, native.BUFFER_USAGE_STATIC_DRAW)
	local written = 0
	while written < length do
		local block, start = read(offset + written)
		local count = math.min(#block - start, length - written)
		assert(native.update_storage_buffer(handle, written, block:sub(start + 1, start + count)),
			"GI buffer upload failed")
		written = written + count
	end
end

function M.release(data)
	for slot, handle in pairs(data.buffers) do
		native.unbind_storage_buffer(handle)
		native.delete_storage_buffer(handle)
		data.buffers[slot] = nil
	end
end

local function load(data, path, limits)
	for _, key in ipairs({ "max_compute_workgroup_size_x", "max_compute_workgroup_invocations" }) do
		assert(not limits[key] or limits[key] >= 128, "GI needs a 128-lane workgroup")
	end
	-- actors.cp reduces four shared vec4 arrays across 128 lanes.
	assert(not limits.max_compute_shared_memory_size or limits.max_compute_shared_memory_size >= 8192,
		"GI needs 8 KiB of compute shared memory")
	local bytes = assert(sys.load_resource(path), "cannot load " .. path .. " (check custom_resources)")
	local size, tag, read = blocks(bytes)
	data.bake_tag = tag
	local graph, samples, scratch = validate(data, size, read, limits)
	upload(data, 6, graph, read, 16)
	upload(data, 7, samples, read, 16 + graph)
	allocate(data, 8, scratch, native.BUFFER_USAGE_DYNAMIC_DRAW)
	allocate(data, 9, 4*(data.n + 1), native.BUFFER_USAGE_DYNAMIC_DRAW)
end

-- The returned owner retains no compressed data or Lua graph copy.
function M.load(path, limits)
	local data = { buffers = {} }
	local ok, err = pcall(load, data, path, limits or {})
	if not ok then
		M.release(data)
		error(path .. ": " .. tostring(err), 0)
	end
	return data
end

return M
