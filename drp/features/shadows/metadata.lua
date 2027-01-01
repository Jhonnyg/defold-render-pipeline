local atlas = require("drp.features.shadows.atlas")
local engine_capacity = require("drp.features.clustered.config").shader_light_capacity
local M = {}

-- Binding 3 begins with the optional DRP light records. Append a lookup by
-- clustered light index, then tightly packed headers and their views. All
-- addresses are absolute float offsets, including the preceding light data.
local HEADER, VIEW = 16, 24
local columns = {}
for col = 0, 3 do
	for row = 0, 3 do columns[#columns + 1] = "m" .. row .. col end
end

function M.pack(jobs, cfg, light_count, base)
	local lookup = engine_capacity + light_count
	local words = lookup
	for _, job in ipairs(jobs) do words = words + HEADER + VIEW * #job.items end
	assert(base + words < 16777216, "shadow addresses exceed exact float range")
	local stream = hash("drp_shadow_maps")
	local b = buffer.create(words, {{ name = stream, type = buffer.VALUE_TYPE_FLOAT32, count = 1 }})
	local data = buffer.get_stream(b, stream)
	for i = 1, lookup do data[i] = 0 end
	local offset = lookup
	local function vec4(x, y, z, w)
		data[offset+1], data[offset+2], data[offset+3], data[offset+4] = x, y, z, w
		offset = offset + 4
	end
	for rank, job in ipairs(jobs) do
		local light, splits = job.light, job.splits or {}
		local size = job.directional and cfg.directional_atlas_size or cfg.atlas_size
		local tile = job.directional and cfg.directional_tile_size or cfg.tile_size
		assert(light.index >= 0 and light.index < lookup, "invalid shadow light index")
		data[light.index + 1] = base + offset
		-- Rank also selects G/B/A in the optional screen-space visibility map.
		vec4(light.type, rank, #job.items,
			job.directional and math.rad(light.angular_diameter) or light.source_radius)
		vec4(light.bias, light.normal_bias, cfg.cascade_blend, job.level or cfg.level)
		vec4(splits[1] or 0, splits[2] or 0, splits[3] or 0, splits[4] or 0)
		vec4(light.position[1], light.position[2], light.position[3], cfg.max_filter_radius)
		for index, item in ipairs(job.items) do
			for i = 1, 16 do data[offset + i] = item.matrix[columns[i]] end
			offset = offset + 16
			local x, y = atlas.viewport(job.tiles[index], size, tile)
			vec4((x + 1) / size, (y + 1) / size, (tile - 2) / size, 1 / size)
			vec4(item.near, item.far, item.scale, 0)
		end
	end
	return buffer.get_bytes(b, stream)
end

return M
