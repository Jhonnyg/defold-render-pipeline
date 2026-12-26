local config = require("drp.internal.config")

local M = { name = "film", label = "Film", requirements = { "float_render_targets" } }
local state = {}
local controls = {
	-- Key, group, label, default and optional numeric bounds.
	{ "vignette_enabled", "Vignette", "Vignette", false },
	{ "vignette_intensity", "Vignette", "Intensity", 0.4, 0, 1 },
	{ "vignette_radius", "Vignette", "Radius", 0.3, 0, 0.99 },
	{ "vignette_softness", "Vignette", "Softness", 1, 0, 1 },
	{ "vignette_roundness", "Vignette", "Roundness", 0, 0, 1 },
	{ "center_x", "Vignette", "Center X", 0.5, 0, 1 },
	{ "center_y", "Vignette", "Center Y", 0.5, 0, 1 },
	{ "grain_enabled", "Grain", "Film grain", false },
	{ "grain_intensity", "Grain", "Intensity", 0.2, 0, 1 },
	{ "grain_size", "Grain", "Size (pixels)", 1, 1, 4 },
	{ "grain_response", "Grain", "Luma response", 1, 0, 1 },
	{ "grain_animated", "Grain", "Animate at 24 fps", true },
	{ "dither_enabled", "Dither", "Dithering", false },
	{ "dither_strength", "Dither", "Strength", 1, 0, 1 },
}

local function value(entry, raw)
	if type(raw) ~= type(entry[4]) then return entry[4] end
	if type(raw) == "boolean" then return raw end
	if raw ~= raw or math.abs(raw) == math.huge then return entry[4] end
	return math.max(entry[5], math.min(entry[6], raw))
end

function M.get_properties()
	local properties = {}
	for i, entry in ipairs(controls) do
		local key, group, label, default, lo, hi = unpack(entry)
		local path = "drp.film_" .. key
		local property = {
			id = key, type = type(default), path = "film." .. key, diagnostic_key = key,
			ui = { label = label, group = group },
		}
		if lo then
			property.default = value(entry, tonumber(config.string(path, "")))
			property.limits = { min = lo, max = hi }
			property.ui.min, property.ui.max, property.ui.step = lo, hi, 0.01
		else
			property.default = config.boolean(path, default)
		end
		properties[i] = property
	end
	return properties
end

function M.initialize()
	state = { phase = 0 }
end

local function unavailable_reason(context, outputs)
	if not state.enabled then return "disabled by profile" end
	if not context.camera then return "no active scene camera" end
	if not outputs or not outputs.linear_target then return "requires active HDR" end
	if state.vignette == 0 and state.grain == 0 and state.dither == 0 then return "zero intensity" end
end

function M.begin_frame(context, outputs)
	local settings = context.profile.settings.film
	if type(settings) ~= "table" then settings = {} end
	for _, entry in ipairs(controls) do
		local key = entry[1]
		state[key] = value(entry, settings[key])
	end
	state.enabled = state.vignette_enabled or state.grain_enabled or state.dither_enabled
	state.vignette = state.vignette_enabled and state.vignette_intensity or 0
	state.grain = state.grain_enabled and state.grain_intensity or 0
	state.dither = state.dither_enabled and state.dither_strength or 0
	state.source, state.produced = nil, false
	state.reason = unavailable_reason(context, outputs)
	if not state.reason then state.source = outputs.linear_target end
end

function M.resolve_scene(context, pass)
	if not state.source or not pass.rendered or pass.target ~= state.source or state.produced then return end
	-- Normalize the center-to-corner distance to one. Equal scales follow
	-- the viewport shape, while aspect correction gives circles in pixels.
	local viewport = context.viewport
	local aspect = (viewport.width / viewport.height) ^ state.vignette_roundness
	local scale = 2 / math.sqrt(1 + aspect * aspect)

	-- Drive grain at film cadence, independent of display refresh. Bound the
	-- seed so every integer stays exactly representable in a shader float.
	local dt = context.dt or 0
	if state.grain > 0 and state.grain_animated and dt > 0 and dt < math.huge then
		state.phase = (state.phase + dt * 24) % 65536
	end
	local seed = state.grain_animated and math.floor(state.phase) or 0
	pass.film = {
		vignette = vmath.vector4(state.vignette, state.vignette_radius, state.vignette_softness, state.grain_response),
		center = vmath.vector4(state.center_x, state.center_y, aspect * scale, scale),
		noise = vmath.vector4(state.grain, state.grain_size, seed, state.dither),
	}
	state.produced = true
end

function M.get_diagnostics()
	local info = {
		enabled = state.enabled, available = state.produced, reason = state.reason,
		passes = 0, target_bytes = 0,
	}
	if state.produced then
		local active = {}
		if state.vignette > 0 then active[#active + 1] = "Vignette" end
		if state.grain > 0 then active[#active + 1] = state.grain_animated and "Grain (24 fps)" or "Static grain" end
		if state.dither > 0 then active[#active + 1] = "8-bit dither" end
		info.debug_note = table.concat(active, "  |  ")
	end
	for _, entry in ipairs(controls) do info[entry[1]] = state[entry[1]] end
	return info
end

function M.finalize()
	state = {}
end

function M.build(graph)
	graph:hook("begin_frame", { optional = { "hdr.target" } })
	if graph:setting("film", "vignette_enabled") or graph:setting("film", "grain_enabled")
		or graph:setting("film", "dither_enabled") then
		graph:hook("resolve_scene", {
			reads = { "scene.color" }, writes = { "post.film" },
		})
	end
end

return M
