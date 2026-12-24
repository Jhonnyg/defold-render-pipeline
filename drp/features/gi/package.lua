-- Native Lightbaker packages contain little-endian DGI4 or DGI5 data in independently
-- compressed DGZ1 blocks. Keep only the most recently decoded block in Lua.
local layout = require("drp.features.gi.config")
local selection = require("drp.features.gi.probe_selection")
local native = require("drp.internal.native")
local M = {}
-- One count and four vec4 values per native light, stored after gi_ids.
local SNAPSHOT_BYTES = 4 + 64 * require("drp.features.clustered.config").shader_light_capacity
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
	local format = header:sub(1, 4)
	assert(format == "DGI4" or format == "DGI5", "unsupported GI version (expected DGI4 or DGI5)")
	data.directions = format == "DGI5"
	local words, samples, rows = u32(header, 5), u32(header, 9), u32(header, 13)
	assert(words >= 32 and size == 16 + 4*(words + samples), "invalid GI package size")
	local function graph(index)
		assert(index < words, "invalid GI graph offset")
		local block, offset = read(16 + 4*index)
		return u32(block, offset + 1)
	end

	local n, groups = graph(1), graph(2)
	-- Surface v2 appends transport-only rows after all receiver IDs.
	-- Earlier consumers reject this version rather than draw the extra rows.
	local receivers, version = graph(4), graph(30)
	assert((version == 1 and receivers == n) or
		(version == 2 and receivers > 0 and receivers < n), "invalid GI graph receiver range")
	data.receivers = receivers
	assert(graph(0) == 0x33305453 and n > 0 and n <= 65535 and groups > 0 and groups <= 1048576 and
		rows > 0 and rows <= 65536 and
		samples == n*104, "unsupported GI graph")
	-- Scratch holds the sources, 128-source reductions, group means, then
	-- one indirect and one fixed direct result per patch, followed by proxy lobes.
	-- The experiment adds one centroid and one view-dependent result per patch.
	local scratch = 16*(5*n + math.ceil(n / 128) + groups + layout.max_proxies * layout.vectors_per_proxy)
	local limit = limits.max_storage_buffer_range
	assert(not limit or limit == 0 or math.max(words*4, samples*4, scratch) <= limit,
		"GI data exceeds the device storage buffer limit")
	data.n, data.groups, data.rows = n, groups, rows
	-- A compaction count, a reuse flag and at most one id per patch.
	data.bytes = (words + samples)*4 + scratch + 4*(n + 2)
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
	local last = lighting + 1 + n*43
	assert(graph(28) == surface and graph(31) == lighting and last <= words,
		"invalid GI surface or lighting section")
	-- DGI5 appends one octahedral 16-bit direction per link.
	if data.directions then
		assert(graph(3) == last and last + n*64 == words, "invalid GI link directions")
	else
		assert(graph(3) == 0 and last == words, "invalid GI lighting section")
	end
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

-- Each source row ends with zero padding up to 128 links. Count the
-- occupied prefix during upload without inflating the graph a second time.
-- A block may begin or end inside a row, so count each segment separately.
local ZERO_ROW = string.rep("\0", 512)

local function count_link_slots(block, start, written, count, first, last)
	local pos = math.max(written, first)
	local stop = math.min(written+count, last)
	local slots = 0
	while pos < stop do
		local size = math.min(512 - (pos-first)%512, stop-pos)/4
		local base = start + pos-written
		local lo, hi = 0, size
		if block:byte(base + 4*size) ~= 0 then lo = size end
		while lo < hi do
			local mid = math.floor((lo+hi)/2)
			local a, b = string.byte(block, base+4*mid+3, base+4*mid+4)
			if a == 0 and b == 0 then hi = mid else lo = mid+1 end
		end
		-- Never underallocate for non-canonical bakes with holes or
		-- nonzero IDs in the tail. Only discard verified zero words.
		if lo < size and block:sub(base+4*lo+1, base+4*size) ~= ZERO_ROW:sub(1, 4*(size-lo)) then lo = size end
		slots = slots + lo
		pos = pos + 4*size
	end
	return slots
end

local function upload(data, slot, length, read, offset, extra, count_links)
	local handle = allocate(data, slot, length + (extra and #extra or 0), native.BUFFER_USAGE_STATIC_DRAW)
	local written = 0
	local first = count_links and (32 + 2*data.groups)*4
	if first then data.link_slots = 0 end
	while written < length do
		local block, start = read(offset + written)
		local count = math.min(#block - start, length - written)
		if first then
			data.link_slots = data.link_slots + count_link_slots(block, start, written, count, first, first + 512*data.n)
		end
		assert(native.update_storage_buffer(handle, written, block:sub(start + 1, start + count)),
			"GI buffer upload failed")
		written = written + count
	end
	if extra then
		for pos = 1, #extra, BLOCK do
			local chunk = extra:sub(pos, pos + BLOCK - 1)
			assert(native.update_storage_buffer(handle, length + pos - 1, chunk), "reflection probe upload failed")
		end
	end
end

function M.release(data)
	for slot, handle in pairs(data.buffers) do
		native.unbind_storage_buffer(handle)
		native.delete_storage_buffer(handle)
		data.buffers[slot] = nil
	end
end

-- Keep the optional probe faces in the same read-only storage buffer.
-- DGI4 and DGI5 both end at a known word offset. Neither file changes.
-- RPL1 stores one fixed-size list of 64 patch indices for every output
-- texel, including a one-texel guard band on 16x16 faces.
local TEXELS = 3*6*18*18
local DEPTH_TEXELS = 6*18*18
local function receiver_bounds(bytes)
	local count = u32(bytes, 5)
	assert(count <= 256 and #bytes >= 8 + count*24 + 16, "invalid reflection receiver count")
	local bounds = {}
	for i = 1, count do
		local box = {}
		for j = 1, 6 do
			local v = u32(bytes, 9 + (i-1)*24 + (j-1)*4)
			box[j] = (v >= 2147483648 and v-4294967296 or v) / 64
			if j > 3 then assert(box[j] >= box[j-3], "invalid reflection receiver bounds") end
		end
		bounds[i] = box
	end
	local start = 9 + count*24
	assert(bytes:sub(start, start+3) == "RPL4", "invalid reflection receiver payload")
	return bytes:sub(start), bounds
end

-- A sentinel after the last texel closes its list. Validate every range
-- before upload since the compute pass indexes the graph with these offsets.
local function check_weighted_hits(bytes, start, texels)
	local refs = start + 4*(texels+1)
	local length = #bytes - refs
	assert(length >= 0 and length % 4 == 0, "invalid reflection probe length")
	local prev = 0
	for i = 0, texels do
		local offset = u32(bytes, start+1+i*4)
		assert(offset >= prev and offset-prev <= 64 and (i > 0 or offset == 0),
			"invalid reflection hit range")
		prev = offset
	end
	assert(prev*4 == length, "invalid reflection probe length")
end

local function probe_data(path, tag)
	if not path or path == "" then return end
	local bytes = assert(sys.load_resource(path), "missing reflection probes " .. path)
	-- nil is unknown (old bake), an empty list is a known matte scene.
	local bounds
	local sparse = bytes:sub(1,4) == "RPL8"
	local weighted = sparse or bytes:sub(1,4) == "RPL7"
	local polished = weighted or bytes:sub(1,4) == "RPL6"
	if polished or bytes:sub(1,4) == "RPL5" then bytes, bounds = receiver_bounds(bytes) end
	local magic = bytes:sub(1,4)
	local depth = magic == "RPL4"
	local emission = magic == "RPL3"
	local sky = depth or emission or magic == "RPL2"
	assert(#bytes >= 16 and (magic == "RPB1" or magic == "RPL1" or sky), "invalid reflection probe header")
	local count, side = u32(bytes,5), u32(bytes,9)
	local relight = magic ~= "RPB1"
	assert(count >= 1 and count <= 8 and side == (relight and 16 or 64), "unsupported reflection probe layout")
	if relight then
		assert(u32(bytes,13) == tag, "reflection links belong to a different GI bake")
	else
		assert(u32(bytes,13) == 3, "unsupported reflection probe layout")
	end
	local words = relight and TEXELS*32 or 3*6*66*66*2
	local body = 4*(388 + count*(16 + words))
	local counts = sky and count*TEXELS or 0
	local geometry, sharp, polished_side = 0, 0, 0
	local polished_offsets
	if depth then
		assert(#bytes >= body + counts + 4, "invalid reflection probe length")
		local flags = u32(bytes, body + counts + 1)
		if polished then
			local mask = math.floor(flags / 65536)
			local size = math.floor(flags / 256) % 256
			assert(size == 32 or size == 64, "invalid polished probe size")
			assert(sparse == (mask > 0) and mask < 4^count, "invalid polished level mask")
			polished_side = size
			-- A contiguous update of probes also spans one contiguous run
			-- of polished texels, even when some probes have no such levels.
			polished_offsets = { [0] = 0 }
			for k = 1, count do
				local bits = sparse and mask % 4 or 3
				assert(bits ~= 1, "invalid polished level mask")
				local levels = bits == 3 and 2 or (bits == 2 and 1 or 0)
				sharp = sharp + levels*6*(size+2)^2
				polished_offsets[k] = sharp
				mask = math.floor(mask / 4)
			end
			flags = flags % 256 - (weighted and 2 or 0)
		end
		assert(flags == 0 or flags == 1, "invalid reflection depth flags")
		emission = flags == 1
		-- One guarded depth cube and, for emissive scenes, one source field.
		geometry = 4 + count*DEPTH_TEXELS*(emission and 12 or 4)
	end
	local colors = emission and count*TEXELS*4 or 0
	-- RPL6 has dense hit lists before the sky and emitter arrays.
	-- RPL7 puts variable-length weighted lists after both arrays.
	local sharp_sky = body + counts + geometry + colors + (weighted and 0 or sharp*128)
	local end_colors = sharp_sky + sharp*(emission and 5 or 1)
	if weighted then
		check_weighted_hits(bytes, end_colors, sharp)
	else
		assert(#bytes == end_colors, "invalid reflection probe length")
	end
	if sharp > 0 then
		assert(not bytes:sub(sharp_sky+1, sharp_sky+sharp):find("[\65-\255]"), "invalid reflection sky count")
	end
	if sky then
		assert(not bytes:sub(body+1, body+counts):find("[\65-\255]"), "invalid reflection sky count")
	end
	return bytes, relight and count*TEXELS or nil, sky, emission, depth, bounds, sharp, polished_side, polished_offsets
end

local function load(data, path, limits, probes, defer_scratch, select_probes, cache, count_links)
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
	local extra, texels, sky, emission, depth, bounds, sharp, polished_side, polished_offsets = probe_data(probes, tag)
	if extra then
		local limit = limits.max_storage_buffer_range
		assert(not limit or limit == 0 or graph + #extra <= limit, "reflection probes exceed device buffer limit")
		data.probes = u32(extra,5)
		-- The shader receives the grid offset as a float, in words.
		if depth and select_probes and #extra/4 <= 16777216 then
			local grid, used = selection.build(extra, data.probes, 16+TEXELS*32, u32)
			if grid and (not limit or limit == 0 or graph + #extra + #grid <= limit) then
				data.selection_offset = #extra/4
				data.selection_words = #grid/4
				data.selection_cells = used
				extra = extra .. grid
			end
		end
		-- The link and probe modes are exclusive. Share the two arrays
		-- for patch centers / outgoing light and glossy results / probe faces.
		-- RPL3 decodes the static emissive layer after the relit faces.
		local slots = (texels or 0) * (emission and 2 or 1) + sharp
		local extra_scratch = 16*math.max(0, slots - data.n)
		scratch = scratch + extra_scratch
		assert(not limit or limit == 0 or scratch <= limit, "reflection scratch exceeds device buffer limit")
		data.probe_texels = texels and texels + sharp
		data.polished_side = polished_side
		data.polished_offsets = polished_offsets
		data.polished_levels = sharp > 0 and sharp / (6*(polished_side+2)^2) or 0
		data.probe_has_sky = sky
		data.probe_emission = emission
		data.probe_depth = depth
		data.glossy_bounds = bounds
		data.bytes = data.bytes + #extra + extra_scratch
	end
	-- With no probes or links in use neither patch centers nor glossy
	-- results are read. Retain the ability to enable reflections later.
	if defer_scratch and not extra then
		data.deferred_scratch = scratch
		scratch = scratch - 32*data.n
		data.bytes = data.bytes - 32*data.n
	end
	upload(data, 6, graph, read, 16, extra, count_links)
	upload(data, 7, samples, read, 16 + graph)
	allocate(data, 8, scratch, native.BUFFER_USAGE_DYNAMIC_DRAW)
	local active = 4*(data.n + 2)
	local limit = limits.max_storage_buffer_range
	if cache and (not limit or limit == 0 or active + SNAPSHOT_BYTES <= limit) then
		data.snapshot_bytes = SNAPSHOT_BYTES
		active = active + SNAPSHOT_BYTES
		data.bytes = data.bytes + SNAPSHOT_BYTES
	end
	-- Even with caching disabled the shaders read a defined zero reuse flag.
	local handle = allocate(data, 9, active, native.BUFFER_USAGE_DYNAMIC_DRAW)
	assert(native.update_storage_buffer(handle, 0, string.rep("\0", 8)), "GI compaction init failed")
end

-- The returned owner retains no compressed data or Lua graph copy.
function M.load(path, limits, probes, defer_scratch, select_probes, cache, count_links)
	local data = { buffers = {} }
	local ok, err = pcall(load, data, path, limits or {}, probes, defer_scratch, select_probes, cache, count_links)
	if not ok then
		M.release(data)
		error(path .. ": " .. tostring(err), 0)
	end
	return data
end

-- All scratch contents are regenerated in the solve. Grow once, never
-- churn the buffer in response to individual diagnostic views.
function M.enable_reflections(data)
	if not data.deferred_scratch then return true end
	local ok, handle, reason = pcall(native.create_storage_buffer, data.deferred_scratch, native.BUFFER_USAGE_DYNAMIC_DRAW)
	if not ok then return false, tostring(handle) end
	if not handle then return false, reason or "cannot grow GI scratch" end
	local old = data.buffers[8]
	data.buffers[8] = handle
	data.bytes = data.bytes + 32*data.n
	data.deferred_scratch = nil
	native.unbind_storage_buffer(old)
	native.delete_storage_buffer(old)
	return true
end

return M
