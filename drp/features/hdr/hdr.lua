local resources = require("drp.internal.resources")
local native = require("drp.internal.native")

local M = { name = "hdr", label = "HDR", requirements = { "float_render_targets" } }

local state = {
	enabled = false,
	available = false,
	render_available = false,
	width = 0,
	height = 0,
	exposure = 0,
}

local function release_target()
	if state.target then
		render.set_render_target(render.RENDER_TARGET_DEFAULT)
		render.delete_render_target(state.target)
		state.target = nil
	end
	state.available = false
	state.width = 0
	state.height = 0
end

local function finite(value, fallback)
	if type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then
		return fallback
	end
	return value
end

local function unavailable_reason(context, width, height)
	if not state.enabled then
		return "disabled by profile"
	end
	
	if not state.render_available then
		return "render runtime unavailable"
	end
	if not native.is_fullscreen_available() then
		return "native fullscreen rendering is unavailable"
	end
	
	if context.debug and context.debug.bypass_post then
		return "scene debug view bypass"
	end
	local lighting = context.profile.settings.lighting or {}
	local debug_view = context.debug and context.debug.view
	local explicit_debug_view = debug_view and debug_view ~= "none"
	if not explicit_debug_view and lighting.cluster_debug == true then
		return "cluster debug bypass"
	end
	
	if width < 1 or height < 1 then
		return "empty viewport"
	end
	
	local caps = context.capabilities or {}
	local supported = (caps.features or {}).float_render_targets
	if supported == false or (caps.strict and supported ~= true) then
		return "floating-point render targets unavailable"
	end
	
	if not graphics.TEXTURE_FORMAT_RGBA16F then
		return "RGBA16F unavailable"
	end
	
	local limits = caps.limits or {}
	for _, entry in ipairs({
		{ width, limits.max_texture_size_2d }, { height, limits.max_texture_size_2d },
		{ width, limits.max_framebuffer_width }, { height, limits.max_framebuffer_height },
	}) do
		if entry[2] and entry[2] > 0 and entry[1] > entry[2] then
			return "viewport exceeds render-target limits"
		end
	end
end

local function configure(context)
	local settings = context.profile and context.profile.settings or {}
	local rendering = settings.rendering or {}
	state.enabled = rendering.hdr == true
	state.exposure = math.max(-16, math.min(16, finite(rendering.hdr_exposure, 0)))
	local viewport = context.viewport or {}
	local width, height = viewport.width or 0, viewport.height or 0
	state.reason = unavailable_reason(context, width, height)
	if state.reason then
		state.failure = nil
		release_target()
		return
	end
	if context.transition then state.failure = nil end
	if state.failure and state.failure.width == width and state.failure.height == height then
		state.reason = state.failure.reason
		return
	end
	local temporal = (settings.antialiasing or {}).method == "taa"
	if state.target and state.width == width and state.height == height and state.temporal == temporal then
		state.available = true
		return
	end
	release_target()
	local desc = {
		[graphics.BUFFER_TYPE_COLOR0_BIT] = {
			format = graphics.TEXTURE_FORMAT_RGBA16F,
			width = width, height = height,
			min_filter = graphics.TEXTURE_FILTER_LINEAR,
			mag_filter = graphics.TEXTURE_FILTER_LINEAR,
			u_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE,
			v_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE,
			flags = render.TEXTURE_BIT,
		},
		[graphics.BUFFER_TYPE_DEPTH_BIT] = {
			format = graphics.TEXTURE_FORMAT_DEPTH,
			width = width, height = height,
			flags = temporal and render.TEXTURE_BIT or nil,
			min_filter = graphics.TEXTURE_FILTER_NEAREST,
			mag_filter = graphics.TEXTURE_FILTER_NEAREST,
		},
	}
	state.temporal = temporal
	state.sampleable_depth = temporal
	local ok, target = pcall(render.render_target, "drp_hdr_scene", desc)
	if temporal and (not ok or not target) then
		-- Keep ordinary HDR available when a sampled attachment can't be allocated.
		state.sampleable_depth = false
		desc[graphics.BUFFER_TYPE_DEPTH_BIT].flags = nil
		ok, target = pcall(render.render_target, "drp_hdr_scene", desc)
	end
	if not ok or not target then
		state.reason = "HDR target allocation failed: " .. tostring(target)
		state.failure = { width = width, height = height, reason = state.reason }
		return
	end
	state.failure = nil
	state.target = target
	state.width, state.height = width, height
	state.available = true
end

function M.initialize()
	assert(resources.declare("hdr.scene", {
		type = "render_target", owner = "hdr", color = "rgba16f", depth = true,
	}))
	state.render_available = _G.render ~= nil and _G.graphics ~= nil and _G.vmath ~= nil
	if state.render_available then
		state.predicate = render.predicate({ "drp_hdr_tonemap" })
		state.constants = render.constant_buffer()
	end
end

function M.begin_frame(context, outputs)
	state.presented_pass = nil
	configure(context)
	if state.available then
		-- Render entries expire every frame, even when the target is reused.
		-- Ensure the resolve can draw before any scene pass selects linear HDR.
		local submitted, err = native.submit_fullscreen("/drp/features/hdr/tonemap.materialc")
		if not submitted then
			state.reason = "HDR fullscreen submission failed: " .. tostring(err)
			state.available = false
		elseif outputs then
			outputs.linear_target = state.target
			outputs.sampleable_depth = state.sampleable_depth
		end
	end
end

function M.configure_scene(context, pass)
	if state.available then
		pass.target = state.target
		pass.linear_output = true
	end
end

function M.render_after_scene(context, pass)
	-- Completion belongs to the scene pass. Never present a target that was not
	-- drawn this frame, or resolve the same pass more than once.
	if not state.available or not pass.rendered or pass.target ~= state.target
		or state.presented_pass == pass then
		return
	end

	-- This is the sole display conversion. Transparent surfaces have already
	-- blended into the linear scene, before exposure and the nonlinear curve.
	render.set_render_target(pass.display_target or render.RENDER_TARGET_DEFAULT)
	render.set_viewport(0, 0, state.width, state.height)
	render.set_camera()
	render.set_view(vmath.matrix4())
	render.set_projection(vmath.matrix4())
	render.disable_state(graphics.STATE_DEPTH_TEST)
	render.disable_state(graphics.STATE_STENCIL_TEST)
	render.disable_state(graphics.STATE_CULL_FACE)
	render.disable_state(graphics.STATE_BLEND)
	render.set_depth_mask(false)
	render.set_color_mask(true, true, true, true)
	state.constants.hdr_settings = vmath.vector4(state.exposure, 0, 0, 0)
	render.enable_texture("texture0", pass.resolved_color or state.target, graphics.BUFFER_TYPE_COLOR0_BIT)
	render.enable_material("drp_hdr_tonemap")
	render.draw(state.predicate, { constants = state.constants })
	render.disable_material()
	render.disable_texture("texture0")
	pass.display_ready = true
	state.presented_pass = pass
end

function M.get_properties()
	return {
		{
			id = "enabled", type = "boolean",
			ui = { label = "Enabled" },
			diagnostic_key = "enabled",
			path = "rendering.hdr", default = false,
		},
		{
			id = "exposure", type = "number",
			ui = { label = "Exposure (EV)", min = -16, max = 16, step = 0.25 },
			diagnostic_key = "exposure",
			path = "rendering.hdr_exposure", default = 0,
			limits = { min = -16, max = 16 },
		},
	}
end

function M.get_diagnostics()
	return {
		enabled = state.enabled,
		available = state.available,
		reason = state.reason,
		width = state.width,
		height = state.height,
		exposure = state.exposure,
		tone_mapper = "aces_fitted",
		color_format = "rgba16f",
		color_bytes = state.width * state.height * 8,
	}
end

function M.finalize()
	release_target()
	state.enabled = false
	state.presented_pass = nil
	state.render_available = false
	state.failure = nil
	state.predicate, state.constants = nil, nil
end

return M
