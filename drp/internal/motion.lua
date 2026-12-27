-- One model-velocity pass for all consumers, independent of temporal history.
-- Color stores pixel motion and coverage. Opaque/masked geometry has its own
-- depth test so it cannot change the hardware depth sampled by other effects.
local frame_camera = require("drp.internal.camera")
local M = {}
local state = {}

local function release()
	if state.motion then
		render.set_render_target(render.RENDER_TARGET_DEFAULT)
		render.delete_render_target(state.motion)
	end
	state = {}
end

function M.trim(needed, planned)
	-- Keep a failed allocation cached while the consumer remains enabled.
	if (state.motion and not needed) or (state.failure and not planned) then release() end
end

local function prepare(context, frame)
	if not frame.motion_requested then return end
	local caps, viewport = context.capabilities or {}, context.viewport or {}
	local camera = context.camera
	if not (caps.features and caps.features.model_history) then
		frame.motion_reason = "requires Defold model history"
	elseif not camera or not camera.view or not camera.projection or not _G.render or not _G.graphics
		or not _G.vmath or not viewport.width or not viewport.height or viewport.width < 1 or viewport.height < 1
		or (context.debug and context.debug.bypass_post) then
		frame.motion_reason = "motion view unavailable"
	elseif not graphics.TEXTURE_FORMAT_RGBA16F or caps.features.float_render_targets == false
		or (caps.strict and not caps.features.float_render_targets) then
		frame.motion_reason = "motion needs RGBA16F"
	end
	if frame.motion_reason then release() return end
	if state.width ~= viewport.width or state.height ~= viewport.height then
		release()
		state.width, state.height = viewport.width, viewport.height
	end
	if context.transition then state.failure = nil end
	if state.failure then frame.motion_reason = state.failure return end
	if not state.motion then
		local ok, target = pcall(render.render_target, "drp_taa_motion", {
			[graphics.BUFFER_TYPE_COLOR0_BIT] = {
				width = state.width, height = state.height, flags = render.TEXTURE_BIT,
				format = graphics.TEXTURE_FORMAT_RGBA16F,
				min_filter = graphics.TEXTURE_FILTER_NEAREST, mag_filter = graphics.TEXTURE_FILTER_NEAREST,
			},
			[graphics.BUFFER_TYPE_DEPTH_BIT] = {
				width = state.width, height = state.height, format = graphics.TEXTURE_FORMAT_DEPTH,
			},
		})
		if not ok or not target then
			state.failure = "motion target allocation failed: " .. tostring(target)
			frame.motion_reason = state.failure
			return
		end
		state.motion = target
		state.surfaces = {
			{ "drp_taa_motion", render.predicate({ "model" }) },
			{ "drp_taa_motion", render.predicate({ "drp_cluster_opaque" }) },
			{ "drp_taa_motion", render.predicate({ "drp_cluster_moving" }) },
			{ "drp_taa_motion_mask", render.predicate({ "drp_cluster_mask" }) },
			{ "drp_taa_motion_skinned", render.predicate({ "drp_gi_receiver_skinned" }) },
		}
		state.transparent = render.predicate({ "drp_cluster_transparent" })
		state.motion_constants = render.constant_buffer()
	end
	frame["motion.target"] = state.motion
end

local function execute(context, pass, frame)
	if frame["scene.motion"] or not state.motion or not pass.rendered then return end
	local camera, previous = context.camera, state.previous
	local continuous = previous and previous.frame + 1 == context.frame
		and previous.component == camera.component and not frame_camera.profile_changed(context.transition)
	state.motion_constants.motion_projection = camera.projection
	state.motion_constants.motion_previous_view = continuous and previous.view or camera.view
	render.set_camera()
	render.set_view(context.camera.view)
	render.set_projection(pass.projection or camera.projection)
	render.set_render_target(state.motion)
	render.set_viewport(0, 0, state.width, state.height)
	render.set_color_mask(true, true, true, true)
	render.set_depth_mask(true)
	render.disable_state(graphics.STATE_BLEND)
	render.disable_state(graphics.STATE_CULL_FACE)
	render.disable_state(graphics.STATE_STENCIL_TEST)
	render.enable_state(graphics.STATE_DEPTH_TEST)
	render.set_depth_func(graphics.COMPARE_FUNC_LEQUAL)
	render.clear({
		[graphics.BUFFER_TYPE_COLOR0_BIT] = vmath.vector4(0, 0, 0, 0),
		[graphics.BUFFER_TYPE_DEPTH_BIT] = 1,
	})
	local options = { constants = state.motion_constants, frustum = pass.frustum, sort_order = render.SORT_FRONT_TO_BACK }
	for _, surface in ipairs(state.surfaces) do
		render.enable_material(surface[1])
		render.draw(surface[2], options)
	end
	if frame.transparent_motion_requested then
		-- Only the private motion depth changes. The nearest qualifying
		-- fragment wins and is tagged separately from opaque TAA history.
		render.enable_material("drp_taa_motion_transparent")
		render.draw(state.transparent, options)
	end
	render.disable_material()
	state.previous = { view = camera.view, component = camera.component, frame = context.frame }
	frame["scene.motion"] = state.motion
	render.disable_state(graphics.STATE_DEPTH_TEST)
	render.set_depth_mask(false)
	render.set_render_target(render.RENDER_TARGET_DEFAULT)
end


function M.build(graph)
	graph:pass({ name = "motion.prepare", stage = "begin_frame", writes = { "motion.target" }, execute = prepare })
	graph:pass({ name = "motion.draw", stage = "resolve_scene",
		reads = { "motion.target", "scene.color" }, writes = { "scene.motion" }, execute = execute })
end

M.finalize = release
return M
