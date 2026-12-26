local config = require("drp.internal.config")
local native = require("drp.internal.native")
local post = require("drp.internal.post")
local resources = require("drp.internal.resources")

local M = { name = "exposure", label = "Exposure", requirements = { "float_render_targets" } }
local state = {}
local stages = { "meter", "reduce", "adapt", "composite" }
local sizes = { 64, 16, 4 }
local target_bytes = 2 * 8 -- two persistent RGBA16F texels
for _, size in ipairs(sizes) do target_bytes = target_bytes + size * size * 8 end
local sliders = {
	-- Key, label, default, minimum, maximum, step.
	{ "min_ev", "Minimum EV", -4, -16, 16, 0.25 },
	{ "max_ev", "Maximum EV", 4, -16, 16, 0.25 },
	{ "brighten_time", "Brighten half-life (s)", 1, 0, 10, 0.05 },
	{ "darken_time", "Darken half-life (s)", 0.25, 0, 10, 0.05 },
	{ "center_weight", "Center weight", 0.5, 0, 1, 0.05 },
}

local function number(value, entry)
	if type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then return entry[3] end
	return math.max(entry[4], math.min(entry[5], value))
end

function M.get_properties()
	local properties = {
		{ id = "enabled", type = "boolean", path = "exposure.enabled", diagnostic_key = "enabled",
		  default = config.boolean("drp.exposure_enabled", false), ui = { label = "Auto exposure" } },
	}
	for _, entry in ipairs(sliders) do
		local key, label, _, lo, hi, step = unpack(entry)
		properties[#properties + 1] = {
			id = key, type = "number", path = "exposure." .. key, diagnostic_key = key,
			default = number(tonumber(config.string("drp.exposure_" .. key, "")), entry),
			limits = { min = lo, max = hi }, ui = { label = label, min = lo, max = hi, step = step },
		}
	end
	return properties
end

function M.initialize()
	for _, name in ipairs({ "exposure.meter", "exposure.history" }) do
		assert(resources.declare(name, { type = "render_target", owner = "exposure", color = "rgba16f" }))
	end
	state = { levels = {}, history = {}, predicates = {}, current = 1 }
	if _G.render and _G.graphics and _G.vmath then
		for _, stage in ipairs(stages) do
			state.predicates[stage] = render.predicate({ "drp_exposure_" .. stage })
		end
		state.meter_constants = render.constant_buffer()
		state.adapt_constants = render.constant_buffer()
	end
end

local function release_history()
	if state.history[1] then render.set_render_target(render.RENDER_TARGET_DEFAULT) end
	for i = #state.history, 1, -1 do
		render.delete_render_target(state.history[i].target)
		state.history[i] = nil
	end
	state.last_frame, state.camera = nil, nil
end

local function unavailable_reason(context, outputs)
	if not state.enabled then return "disabled by profile" end
	if not context.camera then return "no active scene camera" end
	if not outputs or not outputs.linear_target then return "requires active HDR" end
	local limits = (context.capabilities or {}).limits or {}
	if (limits.max_textures_per_stage or 3) < 3 or (limits.max_samplers_per_stage or 3) < 3 then
		return "automatic exposure requires three samplers"
	end
	for _, key in ipairs({ "max_texture_size_2d", "max_framebuffer_width", "max_framebuffer_height" }) do
		if limits[key] and limits[key] > 0 and limits[key] < sizes[1] then return "meter exceeds target limits" end
	end
	if state.failure then return state.failure end
	for _, stage in ipairs(stages) do
		local ok, err = native.submit_fullscreen("/drp/features/exposure/" .. stage .. ".materialc")
		if not ok then return "exposure submission failed: " .. tostring(err) end
	end
end

local function reserve()
	for i, size in ipairs(sizes) do
		local entry, err = post.acquire(size, size, graphics.TEXTURE_FORMAT_RGBA16F)
		if not entry then return err end
		state.levels[i] = entry
	end
	for i = #state.history + 1, 2 do
		local entry, err = post.create_color("drp_exposure_" .. i, 1, 1, graphics.TEXTURE_FORMAT_RGBA16F)
		if not entry then return err end
		state.history[i] = entry
	end
end

function M.begin_frame(context, outputs)
	local settings = context.profile.settings.exposure
	if type(settings) ~= "table" then settings = {} end
	state.enabled = settings.enabled == true
	for _, entry in ipairs(sliders) do state[entry[1]] = number(settings[entry[1]], entry) end
	-- Crossing the sliders locks exposure at the selected minimum.
	state.max_ev = math.max(state.min_ev, state.max_ev)
	state.source, state.produced, state.history_valid = nil, nil, false
	for i = #state.levels, 1, -1 do state.levels[i] = nil end
	if context.transition or not state.enabled then state.failure = nil end
	state.reason = unavailable_reason(context, outputs)
	if not state.reason then
		state.failure = reserve()
		state.reason = state.failure
		if state.failure then
			for _, entry in ipairs(state.levels) do post.cancel(entry) end
		end
	end
	if state.reason then
		release_history()
		return
	end
	state.source = outputs.linear_target
end

function M.resize()
	state.failure = nil
end

function M.on_message(context, message_id)
	if message_id == hash("drp_reset_exposure") then state.last_frame = nil end
end

local function draw(stage, dest, source, constants, previous)
	local color = graphics.BUFFER_TYPE_COLOR0_BIT
	render.set_render_target(dest.target)
	render.set_viewport(0, 0, dest.width, dest.height)
	render.enable_texture("exposure_source", source, color)
	if previous then render.enable_texture("exposure_previous", previous, color) end
	render.enable_material("drp_exposure_" .. stage)
	render.draw(state.predicates[stage], { constants = constants })
	render.disable_material()
	if previous then render.disable_texture("exposure_previous") end
	render.disable_texture("exposure_source")
end

local function fraction(dt, half_life)
	if not state.history_valid or half_life == 0 then return 1 end
	if not dt or dt ~= dt or dt <= 0 then return 0 end
	return 1 - 2 ^ (-dt / half_life)
end

function M.resolve_scene(context, pass)
	if not state.source or not pass.rendered or pass.target ~= state.source or state.produced then return end
	post.fullscreen()
	local levels = state.levels
	state.meter_constants.exposure_settings = vmath.vector4(state.center_weight, 0, 0, 0)
	draw("meter", levels[1], pass.resolved_color or pass.target, state.meter_constants)
	for i = 2, #levels do draw("reduce", levels[i], levels[i - 1].target) end

	-- Never read an uninitialized history texture. A cut or missed frame uses
	-- the current meter as a valid placeholder and moves all the way to target.
	state.history_valid = state.last_frame == context.frame - 1 and state.camera == context.camera.component
	local meter = levels[#levels].target
	local previous = state.history_valid and state.history[state.current].target or meter
	state.current = 3 - state.current
	local dest = state.history[state.current]
	state.adapt_constants.exposure_settings = vmath.vector4(state.min_ev, state.max_ev,
		fraction(context.dt, state.brighten_time), fraction(context.dt, state.darken_time))
	draw("adapt", dest, meter, state.adapt_constants, previous)
	pass.exposure = { target = dest.target, predicate = state.predicates.composite }
	state.camera, state.last_frame, state.produced = context.camera.component, context.frame, context.frame
end

function M.get_debug_views()
	return {
		{ id = "exposure.meter", label = "Exposure meter", kind = "texture",
		  description = "Log luminance relative to middle gray, before bloom and exposure." },
		{ id = "exposure.history", label = "Exposure adaptation", kind = "texture",
		  description = "Automatic EV in cyan, target in amber. Center is 0 EV, one stop per tick." },
	}
end

function M.get_debug_source(context, id)
	if not state.produced or state.produced ~= context.frame then return nil, state.reason or "exposure did not run" end
	local entry = id == "exposure.meter" and state.levels[1] or state.history[state.current]
	return { target = entry.target, width = entry.width, height = entry.height,
		attachment = graphics.BUFFER_TYPE_COLOR0_BIT, mode = id }
end

function M.get_diagnostics()
	local active = state.produced ~= nil
	local info = {
		enabled = state.enabled, available = active, reason = state.reason, history_valid = state.history_valid,
		passes = active and #sizes + 1 or 0, target_bytes = state.source and target_bytes or 0,
	}
	if active then info.debug_note = "Adjust EV compensation in the HDR tab." end
	for _, entry in ipairs(sliders) do info[entry[1]] = state[entry[1]] end
	return info
end

function M.finalize()
	release_history()
	state = {}
end

function M.build(graph)
	graph:hook("begin_frame", { optional = { "hdr.target" } })
	if graph:setting("exposure", "enabled") then
		graph:hook("resolve_scene", {
			reads = { "scene.color" }, optional = { "scene.resolved" }, writes = { "post.exposure" },
		})
	end
end

return M
