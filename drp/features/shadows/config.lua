local project = require("drp.internal.config")
local M = {}
local levels = { hard = 1, pcf = 2, pcss = 3, pcss_high = 4 }

local function number(value, default, low, high)
	if type(value) ~= "number" or value ~= value then
		value = default
	end
	return math.max(low, math.min(high, value))
end

local function integer(value, default, low, high)
	return math.floor(number(value, default, low, high))
end

function M.properties()
	local filter = project.string("drp.shadows_quality", "profile")
	local props = {
		{ id = "enabled", type = "boolean", path = "shadows.enabled", diagnostic_key = "enabled",
		  default = project.boolean("drp.shadows_enabled", false), ui = { label = "Enabled" } },
		{ id = "depth_prepass", type = "boolean", path = "shadows.depth_prepass", diagnostic_key = "depth_prepass",
		  default = project.boolean("drp.shadows_depth_prepass", true), ui = { label = "PCSS depth prepass" } },
		-- Profiles keep their quality setting. A project or live control can
		-- override the filter without changing the preset's resource budgets.
		{ id = "quality", type = "enum", path = "shadows.filter", diagnostic_key = "quality",
		  options = { "profile", "hard", "pcf", "pcss", "pcss_high" },
		  default = levels[filter] and filter or "profile", ui = { label = "Filtering" } },
	}
	local function add(key, label, default, low, high, step)
		props[#props + 1] = {
			id = key, type = "number", path = "shadows." .. key, diagnostic_key = key,
			default = default, integer = step >= 1, limits = { min = low, max = high },
			ui = { label = label, min = low, max = high, step = step },
		}
	end
	local distance = tonumber(project.string("drp.shadows_distance", ""))
	add("distance", "Shadow distance", number(distance, 100, 0.1, 100000), 0.1, 100000, 0.5)
	local contacts = tonumber(project.string("drp.shadows_contact_lights", "0"))
	add("contact_lights", "Contact lights", integer(contacts, 0, 0, 3), 0, 3, 1)
	add("contact_length", "Contact ray length", 0.3, 0.001, 10, 0.01)
	add("contact_thickness", "Contact thickness", 0.08, 0.001, 2, 0.005)
	add("contact_strength", "Contact strength", 0.85, 0, 1, 0.01)
	add("contact_steps", "Contact steps", 14, 4, 16, 1)
	add("caster_distance", "Caster depth padding", 100, 0.1, 100000, 0.5)
	add("directional_cascades", "Cascades", 2, 1, 4, 1)
	add("cascade_blend", "Cascade blend", 0.1, 0, 0.3, 0.01)
	add("split_lambda", "Logarithmic split weight", 0.6, 0, 1, 0.05)
	add("max_filter_radius", "Filter radius (texels)", 12, 1, 32, 1)
	add("max_updates_per_frame", "View updates per frame", 32, 0, 80, 1)
	add("max_pcss_point_lights", "PCSS point lights", 2, 0, 64, 1)
	add("max_shadowed_local_lights", "Local lights", 4, 0, 64, 1)
	add("max_shadowed_directional_lights", "Directional lights", 1, 0, 4, 1)
	add("atlas_size", "Local atlas size", 2048, 64, 4096, 64)
	add("tile_size", "Local tile size", 256, 64, 4096, 64)
	add("directional_atlas_size", "Directional atlas size", 2048, 64, 4096, 64)
	add("directional_tile_size", "Cascade tile size", 1024, 64, 4096, 64)
	return props
end

function M.resolve(settings, limits)
	settings, limits = settings or {}, limits or {}
	local size_limit = 4096
	for _, name in ipairs({ "max_texture_size_2d", "max_framebuffer_width", "max_framebuffer_height" }) do
		local value = limits[name]
		if value and value > 0 then
			size_limit = math.min(size_limit, value)
		end
	end

	-- Convert profile intent into bounded atlas and shader allocations.
	local quality = levels[settings.filter] and settings.filter or settings.quality or "pcf"
	local level = levels[quality] or 0
	local size = integer(settings.atlas_size, 2048, 64, size_limit)
	local tile = integer(settings.tile_size, 256, 64, size)
	local directional_size = integer(settings.directional_atlas_size, 2048, 64, size_limit)
	local directional_tile = integer(settings.directional_tile_size, 1024, 64, directional_size)

	return {
		enabled = settings.enabled == true and level > 0 and size_limit >= 64,
		depth_prepass = settings.depth_prepass ~= false,
		quality = quality,
		level = level,
		atlas_size = size,
		tile_size = tile,
		directional_atlas_size = directional_size,
		directional_tile_size = directional_tile,
		local_capacity = math.min(64, math.floor(size / tile)^2),
		directional_capacity = math.min(16, math.floor(directional_size / directional_tile)^2),
		max_pcss_point_lights = integer(settings.max_pcss_point_lights, 2, 0, 64),
		max_shadowed_local_lights = integer(settings.max_shadowed_local_lights, 4, 0, 64),
		max_shadowed_directional_lights = integer(settings.max_shadowed_directional_lights, 1, 0, 4),
		directional_cascades = integer(settings.directional_cascades, 2, 1, 4),
		max_updates_per_frame = integer(settings.max_updates_per_frame, 32, 0, 80),
		max_filter_radius = integer(settings.max_filter_radius, 12, 1, math.min(32, math.floor(math.min(tile, directional_tile) / 4))),
		distance = number(settings.distance, 100, 0.1, 100000),
		contact_lights = integer(settings.contact_lights, 0, 0, 3),
		contact_length = number(settings.contact_length, 0.3, 0.001, 10),
		contact_thickness = number(settings.contact_thickness, 0.08, 0.001, 2),
		contact_strength = number(settings.contact_strength, 0.85, 0, 1),
		contact_steps = integer(settings.contact_steps, 14, 4, 16),
		caster_distance = number(settings.caster_distance, 100, 0.1, 100000),
		cascade_blend = number(settings.cascade_blend, 0.1, 0, 0.3),
		split_lambda = number(settings.split_lambda, 0.6, 0, 1),
	}
end

return M
