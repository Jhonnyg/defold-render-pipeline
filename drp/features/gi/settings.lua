-- GI quality is independent of the renderer's forward / forward+ quality.
-- Keep project defaults, the F1 controls and the runtime property API together.
local config = require("drp.internal.config")
local M = { MAX_BOUNCES = 4 }

local quality = { "standard", "high", "ultra" }
local reflections = { "auto", "off", "probes", "hybrid" }
local profiles = {
	standard = { budget_mib = 240, bounces = 2, hybrid = false, layers = false },
	high     = { budget_mib = 256, bounces = 4, hybrid = true,  layers = false },
	ultra    = { budget_mib = 272, bounces = 4, hybrid = true,  layers = true },
}

-- Project keys must be unambiguous even on engines that match command-line
-- overrides by prefix. Keep the short field names used by gi_lighting in Lua.
local project_keys = {
	a = "group_a", b = "group_b", reflect = "object_bounce", block = "object_occlusion",
}

local function key(id)
	return "drp.gi_" .. (project_keys[id] or id)
end

local function choice(id, label, options, value, fallback)
	local valid = false
	for _, option in ipairs(options) do
		if option == value then valid = true end
	end
	if not valid then
		print(("DRP unknown gi_%s '%s', using %s"):format(id, value, fallback))
		value = fallback
	end
	return {
		id = id, type = "enum", path = "lighting.gi_" .. id,
		default = value, options = options, ui = { label = label },
	}
end

local function toggle(id, label, default)
	return {
		id = id, type = "boolean", path = "lighting.gi_" .. id, diagnostic_key = id,
		default = config.boolean(key(id), default), ui = { label = label },
	}
end

local function slider(id, label, default, min, max, step)
	local value = tonumber(config.string(key(id), "")) or default
	if value ~= value then value = default end
	if step == 1 then value = math.floor(value + 0.5) end
	return {
		id = id, type = "number", path = "lighting.gi_" .. id, diagnostic_key = id,
		default = math.max(min, math.min(max, value)), integer = step == 1,
		limits = { min = min, max = max },
		ui = { label = label, min = min, max = max, step = step },
	}
end

local function gain(id, label)
	return slider(id, label, 1, 0, 8, 0.1)
end

-- A working-set target, not a device limit. Never silently change profiles.
function M.budget(profile)
	return (profiles[profile] or profiles.high).budget_mib * 1024 * 1024
end

function M.properties()
	local result = { choice("profile", "GI quality", quality, config.string("drp.gi_profile", "high"):lower(), "high") }
	if config.string("drp.gi_probe_path", "") ~= "" then
		result[2] = choice("reflections", "Reflections", reflections,
			config.string("drp.gi_reflections", "auto"):lower(), "auto")
	end
	result[#result+1] = toggle("enabled", "Diffuse bounce", true)
	result[#result+1] = gain("strength", "Bounce strength")
	local base, a, b = config.string("drp.gi_group_labels", ""):match("^([^,]+),([^,]+),([^,]+)$")
	result[#result+1] = gain("base", base and base ~= "Base" and base or "Sky and fixed lights")
	result[#result+1] = gain("a", a and a ~= "A" and a or "Light group A")
	result[#result+1] = gain("b", b and b ~= "B" and b or "Light group B")
	result[#result+1] = toggle("emission_bounce", "Emissive bounce", true)
	result[#result+1] = toggle("reflect", "Object bounce", true)
	result[#result+1] = toggle("block", "Object occlusion", true)
	return result
end

-- Resolve each frame so a quality change updates diffuse and specular
-- together. The probe file and its resolution belong to the bake.
function M.apply(state, settings)
	local probes = state.data ~= nil and (state.data.probes or 0) > 0
	state.enabled = settings.gi_enabled ~= false
	state.profile = profiles[settings.gi_profile] and settings.gi_profile or "high"
	local profile = profiles[state.profile]
	local mode = settings.gi_reflections or "auto"
	if mode == "auto" then mode = profile.hybrid and "hybrid" or "probes" end
	state.bounces = state.enabled and profile.bounces or 1
	state.specular = probes and mode ~= "off"
	state.hybrid = state.specular and mode == "hybrid"
	state.layers = profile.layers
	state.adaptive = state.data ~= nil and state.data.edge_hints
end

return M
