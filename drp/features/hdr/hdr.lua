local resources = require("drp.internal.resources")
local native = require("drp.internal.native")
local post = require("drp.internal.post")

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
	local caps = context.capabilities or {}
	local supported = (caps.features or {}).sampleable_depth
	local request_depth = (settings.post or {}).dof == true and render.TEXTURE_BIT ~= nil
		and supported ~= false and (not caps.strict or supported == true)
	if context.transition then state.failure = nil end
	if state.failure and state.failure.width == width and state.failure.height == height
		and state.depth_requested == request_depth then
		state.reason = state.failure.reason
		return
	end
	-- Keep an ordinary depth fallback until the request or viewport changes.
	-- Disabling DoF after a failed request can reuse that same attachment.
	if state.target and state.width == width and state.height == height
		and (state.depth_requested == request_depth or state.sampleable_depth == request_depth) then
		state.depth_requested = request_depth
		state.available = true
		return
	end
	release_target()
	state.depth_requested = request_depth
	local attachments = {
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
		},
	}
	local depth = attachments[graphics.BUFFER_TYPE_DEPTH_BIT]
	if request_depth then
		depth.flags = render.TEXTURE_BIT
		depth.min_filter = graphics.TEXTURE_FILTER_NEAREST
		depth.mag_filter = graphics.TEXTURE_FILTER_NEAREST
		depth.u_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE
		depth.v_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE
	end
	local ok, target = pcall(render.render_target, "drp_hdr_scene", attachments)
	if request_depth and (not ok or not target) then
		-- Depth sampling is optional. Preserve HDR for all other effects.
		depth.flags = nil
		ok, target = pcall(render.render_target, "drp_hdr_scene", attachments)
	end
	if not ok or not target then
		state.reason = "HDR target allocation failed: " .. tostring(target)
		state.failure = { width = width, height = height, reason = state.reason }
		return
	end
	state.failure = nil
	state.target = target
	state.sampleable_depth = depth.flags ~= nil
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
		state.zero = vmath.vector4(0, 0, 0, 0)
		state.no_noise = vmath.vector4(0, 1, 0, 0)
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
	post.fullscreen()
	local bloom, exposure, grading = pass.bloom, pass.exposure, pass.grading
	local constants = grading and grading.constants or state.constants
	local gain = bloom and bloom.intensity
	constants.hdr_settings = bloom and vmath.vector4(state.exposure,
		gain * bloom.tint_r, gain * bloom.tint_g, gain * bloom.tint_b) or vmath.vector4(state.exposure, 0, 0, 0)
	-- Both presentation buffers persist. Reset the selected one on every
	-- draw, including after a profile change or a switch to/from grading.
	local film = pass.film
	constants.film_vignette = film and film.vignette or state.zero
	constants.film_center = film and film.center or state.zero
	constants.film_noise = film and film.noise or state.no_noise
	local scene = pass.resolved_color or state.target
	local color = graphics.BUFFER_TYPE_COLOR0_BIT
	render.enable_texture("texture0", scene, color)
	-- Each more capable composite can also present without the earlier
	-- effects. Keep every sampler valid even when its branch is skipped.
	local composite = grading or exposure or bloom
	if composite then render.enable_texture("bloom_color", bloom and bloom.target or scene, color) end
	if exposure or grading then render.enable_texture("exposure_state", exposure and exposure.target or scene, color) end
	if grading then render.enable_texture("grading_lut", grading.lut or scene) end
	local material = grading and "drp_grading_composite" or exposure and "drp_exposure_composite"
		or bloom and "drp_bloom_composite" or "drp_hdr_tonemap"
	render.enable_material(material)
	render.draw(composite and composite.predicate or state.predicate, { constants = constants })
	render.disable_material()
	if grading then render.disable_texture("grading_lut") end
	if exposure or grading then render.disable_texture("exposure_state") end
	if composite then render.disable_texture("bloom_color") end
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
	state.zero, state.no_noise = nil, nil
end

return M
