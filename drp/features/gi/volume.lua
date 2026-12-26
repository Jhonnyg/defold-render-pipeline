-- Optional receive-only L1 volume. The DGV1 trailer binds the visibility
-- records to the exact DGZ1 bake and declares the directional patch layout.
local native = require("drp.internal.native")
local M = {}

local function word(s, i)
	local a, b, c, d = s:byte(1+4*i, 4+4*i)
	return a + 256*(b + 256*(c + 256*d))
end

function M.load(data, path, limits)
	local bytes = assert(sys.load_resource(path), "cannot load " .. path)
	local trailer = #bytes/4 - 3
	assert(#bytes >= 44 and #bytes%4 == 0 and bytes:sub(-12, -9) == "DGV1", "invalid GI volume version")
	local layout = word(bytes, trailer+1)
	assert(layout <= 1 and word(bytes, trailer+2) == data.bake_tag and word(bytes, 3) == data.n,
		"GI volume does not match the surface bake")
	local x, y, z = word(bytes, 0), word(bytes, 1), word(bytes, 2)
	local count = x*y*z
	assert(x >= 2 and y >= 2 and z >= 2 and count <= 65535, "invalid GI volume dimensions")
	for i = 4, 6 do
		assert(word(bytes, i)%0x80000000 < 0x7f800000, "invalid GI volume origin")
	end
	local spacing = word(bytes, 7)
	assert(spacing >= 0x00800000 and spacing < 0x7f000000, "invalid GI volume spacing")
	assert(trailer == 8 + 129*count + layout*17*data.n, "invalid GI volume size")
	local size = 5*16*count
	-- The projection reads graph, patch samples, scratch and links, then
	-- writes the field. Reserve the clustered path's six SSBO slots.
	local slots = limits.max_storage_buffers_per_stage
	assert(not slots or slots >= 6, "insufficient GI volume storage buffer slots")
	local limit = limits.max_storage_buffer_range
	assert(not limit or limit == 0 or math.max(#bytes, size) <= limit, "GI volume exceeds storage buffer range")
	-- Ray hits are checked against graph[1] by volume.cp. Nearest ids
	-- are also consumed by custom materials, so validate those up front.
	for i = 8, 8 + 129*count - 1, 129 do
		assert(word(bytes, i) < data.n and word(bytes, i+1) <= 1 and word(bytes, i+2) < 8,
			"invalid GI volume site")
		for j = i+3, i+5 do
			assert(word(bytes, j)%0x80000000 < 0x7f800000, "invalid GI volume position")
		end
		for j = i+6, i+32 do
			assert(word(bytes, j) < 0x7f800000, "invalid GI volume distance")
		end
		for j = i+33, i+128 do
			local hit = word(bytes, j)
			assert(hit < data.n or hit >= 0xfffffffe, "invalid GI volume hit")
		end
	end
	if layout == 1 then
		for start = 8+129*count, trailer-1, 17 do
			for i = start+8, start+15 do
				assert(bytes:byte(4*i+4) <= 16, "invalid GI volume sky count")
			end
		end
	end
	-- Owned by package.release, including partially successful allocations.
	data.buffers[10] = assert(native.create_storage_buffer(#bytes, native.BUFFER_USAGE_STATIC_DRAW, bytes))
	data.buffers[11] = assert(native.create_storage_buffer(size, native.BUFFER_USAGE_DYNAMIC_DRAW))
	data.volume_bytes = #bytes + size
	data.bytes = data.bytes + data.volume_bytes
	data.sites, data.directional = count, layout == 1
end

-- A scene feature may supply a linear sky and light direction in configure_scene.
-- These colors affect only the indirect solution. The caller owns the day curve.
function M.configure(state, pass)
	local params = pass.gi_daylight or (state.override and state.override.volume)
	if type(params) ~= "table" then params = {} end
	state.compute.volume_key = params.key or vmath.vector4(1, 1, 1, 0)
	local sky = params.sky or vmath.vector4()
	state.compute.volume_sky = sky
	state.compute.volume_sun = params.sun or vmath.vector4(0, 1, 0, 0)
	state.compute.volume_fill = params.fill or vmath.vector4()
	local options = vmath.vector4(state.volume_mode or 3, state.data.directional and (state.bounces > 1 and 2 or 1) or 0, state.gains.y, state.gains.z)
	state.compute.gi_volume_options = options
	pass.constants.gi_volume_options = options
	pass.constants.volume_sky = sky
	pass.gi_volume_models = state.volume_models
end

function M.prepare(state, pass, dispatch)
	local data = state.data
	if (state.volume_mode or 3) == 3 then dispatch("volume", data.sites) end
	for slot = 10, 11 do
		pass.storage_buffers[#pass.storage_buffers+1] = { handle = data.buffers[slot], set = 2, binding = slot }
	end
end

return M
