local config = require("drp.internal.config")
local native = require("drp.internal.native")

local M = { name = "grading", label = "Grading", requirements = { "float_render_targets" } }
local state = {}
local sliders = {
	-- Key, label, neutral value, minimum, maximum, optional group.
	{ "strength", "Overall strength", 1, 0, 1 },
	{ "lut_strength", "LUT strength", 1, 0, 1 },
	{ "temperature", "Temperature", 0, -1, 1, "Basic" },
	{ "tint", "Tint", 0, -1, 1, "Basic" },
	{ "contrast", "Contrast", 1, 0, 2, "Basic" },
	{ "saturation", "Saturation", 1, 0, 2, "Basic" },
}
for _, range in ipairs({
	{ "filter", "Filter", "Filter" }, { "shadows", "Shadow", "Low" },
	{ "midtones", "Midtone", "Mid" }, { "highlights", "Highlight", "High" },
}) do
	for _, channel in ipairs({ "red", "green", "blue" }) do
		local key = range[1] .. "_" .. channel:sub(1, 1)
		sliders[#sliders + 1] = { key, range[2] .. " " .. channel, 1, 0, 2, range[3] }
	end
end

local function number(value, entry)
	if type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then return entry[3] end
	return math.max(entry[4], math.min(entry[5], value))
end

function M.get_properties()
	local properties = {
		{ id = "enabled", type = "boolean", path = "grading.enabled", diagnostic_key = "enabled",
		  default = config.boolean("drp.grading_enabled", false), ui = { label = "Color grading" } },
	}
	for _, entry in ipairs(sliders) do
		local key, label, _, lo, hi, group = unpack(entry)
		properties[#properties + 1] = {
			id = key, type = "number", path = "grading." .. key, diagnostic_key = key,
			default = number(tonumber(config.string("drp.grading_" .. key, "")), entry),
			limits = { min = lo, max = hi }, ui = { label = label, group = group, min = lo, max = hi, step = 0.01 },
		}
	end
	return properties
end

function M.initialize()
	state = { project_lut = config.string("drp.grading_lut", "") }
	if _G.render and _G.graphics and _G.vmath then
		state.predicate = render.predicate({ "drp_grading_composite" })
		state.constants = render.constant_buffer()
	end
end

function M.on_message(context, message_id, message)
	if message_id == hash("drp_set_color_lut") then state.selected = message.texture end
end

-- Keep only the resource reference across frames. The owner may unload the
-- texture or replace the underlying handle during a hot reload.
local function lookup(path)
	if not path or path == "" or state.lut_strength == 0 then return end
	if not _G.resource or not resource.get_texture_info then return nil, "texture lookup unavailable" end
	local ok, info = pcall(resource.get_texture_info, path)
	if not ok or not info or not info.handle then return nil, "LUT texture is not loaded" end
	if info.type ~= graphics.TEXTURE_TYPE_2D or info.height < 2 or info.width ~= info.height * info.height then
		return nil, "LUT must be a horizontal N*N by N strip"
	end
	return info
end

local function prepare(context, outputs, settings)
	if not state.enabled then return "disabled by profile" end
	if state.strength == 0 then return "zero strength" end
	if not context.camera then return "no active scene camera" end
	if not outputs or not outputs.linear_target then return "requires active HDR" end
	state.lut, state.lut_reason = lookup(state.selected or settings.lut or state.project_lut)
	if not state.adjust and not state.lut then return state.lut_reason or "neutral settings" end
	local limits = (context.capabilities or {}).limits or {}
	if (limits.max_textures_per_stage or 4) < 4 or (limits.max_samplers_per_stage or 4) < 4 then
		return "grading requires four samplers"
	end
	local submitted, err = native.submit_fullscreen("/drp/features/grading/composite.materialc")
	if not submitted then return "grading submission failed: " .. tostring(err) end
	state.source = outputs.linear_target
end

function M.begin_frame(context, outputs)
	local settings = context.profile.settings.grading
	if type(settings) ~= "table" then settings = {} end
	state.enabled = settings.enabled == true
	state.source, state.lut, state.lut_reason = nil, nil, nil
	state.produced, state.adjust = false, false
	for _, entry in ipairs(sliders) do
		local key = entry[1]
		state[key] = number(settings[key], entry)
		if key ~= "strength" and key ~= "lut_strength" and state[key] ~= entry[3] then
			state.adjust = true
		end
	end
	state.reason = prepare(context, outputs, settings)
end

local function white_balance(automatic)
	-- Opposing red/blue and green/magenta gains in stops. Normalize the
	-- luminance of a neutral surface before the user's independent RGB filter.
	local r = 2 ^ (0.5 * state.temperature)
	local g = 2 ^ (-0.5 * state.tint)
	local b = 1 / r
	local y = 0.2126 * r + 0.7152 * g + 0.0722 * b
	return vmath.vector4(r * state.filter_r / y, g * state.filter_g / y, b * state.filter_b / y,
		automatic and 1 or 0)
end

function M.resolve_scene(context, pass)
	if not state.source or not pass.rendered or pass.target ~= state.source or state.produced then return end
	local c = state.constants
	c.grading_settings = vmath.vector4(state.strength, state.contrast, state.saturation,
		state.lut and state.lut_strength or 0)
	c.grading_balance = white_balance(pass.exposure)
	c.grading_shadows = vmath.vector4(state.shadows_r, state.shadows_g, state.shadows_b, state.adjust and 1 or 0)
	c.grading_midtones = vmath.vector4(state.midtones_r, state.midtones_g, state.midtones_b, 0)
	c.grading_highlights = vmath.vector4(state.highlights_r, state.highlights_g, state.highlights_b, 0)
	pass.grading = { constants = c, predicate = state.predicate, lut = state.lut and state.lut.handle }
	state.produced = true
end

function M.get_diagnostics()
	local info = {
		enabled = state.enabled, available = state.produced, reason = state.reason,
		lut_size = state.lut and state.lut.height or 0, lut_reason = state.lut_reason,
		passes = 0, target_bytes = 0,
	}
	if state.produced then
		info.debug_note = state.lut_reason or (state.lut and ("%d x %d LUT"):format(state.lut.width, state.lut.height)
			or "Color controls only")
	end
	for _, entry in ipairs(sliders) do info[entry[1]] = state[entry[1]] end
	return info
end

function M.finalize()
	state = {}
end

function M.build(graph)
	graph:hook("begin_frame", { optional = { "hdr.target" } })
	if graph:setting("grading", "enabled") then
		graph:hook("resolve_scene", {
			reads = { "scene.color" }, optional = { "post.exposure" }, writes = { "post.grading" },
		})
	end
end

return M
