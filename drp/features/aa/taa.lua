-- The scene, motion and cluster grid share one jittered projection.
-- History is on a stable output grid and never includes GUI or debug draws.
local native = require("drp.internal.native")
local resources = require("drp.internal.resources")

local M = {}
local state = {}

local function radical_inverse(n, base)
	local value, weight = 0, 1
	while n > 0 do
		weight = weight / base
		value = value + (n % base) * weight
		n = math.floor(n / base)
	end
	return value
end

-- Center each complete sequence to avoid a persistent subpixel image shift.
local function samples(count)
	local result, x, y = {}, 0, 0
	for i = 1, count do
		local u, v = radical_inverse(i, 2), radical_inverse(i, 3)
		result[i] = { u, v }
		x, y = x + u, y + v
	end
	for _, sample in ipairs(result) do
		sample[1], sample[2] = sample[1] - x / count, sample[2] - y / count
	end
	return result
end

local sequences = { high = samples(8), ultra = samples(16) }

function M.initialize()
	state = {}
	for _, name in ipairs({ "history_a", "history_b", "scene", "motion" }) do
		assert(resources.declare("aa." .. name, {
			type = "render_target", owner = "aa",
			color = name == "scene" and "rgba8" or "rgba16f", depth = name == "scene" or name == "motion",
		}))
	end
	if _G.render and _G.graphics and _G.vmath then
		state.resolve = render.predicate({ "drp_taa_resolve" })
		state.resolve_motion = render.predicate({ "drp_taa_resolve_motion" })
		state.surfaces = {
			{ "drp_taa_motion", render.predicate({ "model" }) },
			{ "drp_taa_motion", render.predicate({ "drp_cluster_opaque" }) },
			{ "drp_taa_motion_mask", render.predicate({ "drp_cluster_mask" }) },
			{ "drp_taa_motion_skinned", render.predicate({ "drp_gi_receiver_skinned" }) },
		}
		state.motion_constants = render.constant_buffer()
		state.present = render.predicate({ "drp_taa_present" })
		state.constants = render.constant_buffer()
	end
end

function M.reset()
	state.previous, state.age, state.index = nil, 0, 0
end

function M.release()
	if state.read or state.write or state.scene then
		render.set_render_target(render.RENDER_TARGET_DEFAULT)
		for _, key in ipairs({ "read", "write", "scene", "motion" }) do
			if state[key] then render.delete_render_target(state[key]) end
			state[key] = nil
		end
	end
	state.pass, state.current, state.source, state.produced = nil, nil, nil, nil
	state.motion_failure = nil
	M.reset()
end

local function allocate(width, height, hdr)
	local function target(name, scene)
		local desc = {
			[graphics.BUFFER_TYPE_COLOR0_BIT] = {
				width = width, height = height, flags = render.TEXTURE_BIT,
				format = scene and graphics.TEXTURE_FORMAT_RGBA or graphics.TEXTURE_FORMAT_RGBA16F,
				min_filter = graphics.TEXTURE_FILTER_LINEAR, mag_filter = graphics.TEXTURE_FILTER_LINEAR,
				u_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE, v_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE,
			},
		}
		if scene then
			desc[graphics.BUFFER_TYPE_DEPTH_BIT] = {
				width = width, height = height, flags = render.TEXTURE_BIT,
				format = graphics.TEXTURE_FORMAT_DEPTH,
				min_filter = graphics.TEXTURE_FILTER_NEAREST, mag_filter = graphics.TEXTURE_FILTER_NEAREST,
			}
		end
		return assert(render.render_target("drp_taa_" .. name, desc))
	end
	state.read = target("history_a")
	state.write = target("history_b")
	if not hdr then state.scene = target("scene", true) end
	state.width, state.height, state.hdr = width, height, hdr
end

-- The model pass is optional. Losing it must never disable camera reprojection.
local function release_motion()
	if state.motion then
		render.set_render_target(render.RENDER_TARGET_DEFAULT)
		render.delete_render_target(state.motion)
		state.motion = nil
		M.reset()
	end
end

local function configure_motion(context)
	local caps = context.capabilities or {}
	local limits = caps.limits or {}
	local reason
	if context.profile.settings.antialiasing.motion_vectors == false then
		reason = "disabled by profile"
	elseif not (caps.features and caps.features.model_history) then
		reason = "requires Defold model history"
	elseif (limits.max_textures_per_stage or 4) < 4 or (limits.max_samplers_per_stage or 4) < 4 then
		reason = "motion vectors need four texture samplers"
	end
	if reason then
		release_motion()
		state.motion_failure = nil
		return reason
	end
	if context.transition then state.motion_failure = nil end
	if state.motion_failure then return state.motion_failure end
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
			state.motion_failure = "motion target allocation failed: " .. tostring(target)
			return state.motion_failure
		end
		state.motion = target
		M.reset()
	end
end

local function unsupported(context, outputs)
	local caps = context.capabilities or {}
	local features = caps.features or {}
	local limits = caps.limits or {}
	if not graphics.TEXTURE_FORMAT_RGBA16F or not render.TEXTURE_BIT
		or features.float_render_targets == false or features.sampleable_depth == false
		or (caps.strict and not (features.float_render_targets and features.sampleable_depth)) then
		return "TAA needs RGBA16F and sampleable depth"
	end
	if outputs.linear_target and not outputs.sampleable_depth then
		return "HDR depth is not sampleable"
	end
	if (limits.max_textures_per_stage or 3) < 3 or (limits.max_samplers_per_stage or 3) < 3 then
		return "TAA needs three texture samplers"
	end
	local camera = context.camera
	if not camera.view or not camera.projection or not camera.near or not camera.far
		or not (camera.near > 0 and camera.far > camera.near and camera.far < math.huge) then
		return "TAA requires a positive camera depth range"
	end
end

-- Return a reason before changing the projection so AA can still select SMAA.
function M.begin_frame(context, quality, outputs)
	state.pass, state.produced = nil, nil
	local reason = unsupported(context, outputs)
	if reason then return reason end
	local w, h = context.viewport.width, context.viewport.height
	local hdr = outputs.linear_target ~= nil
	local failure = state.failure
	if failure and not context.transition and failure.w == w and failure.h == h and failure.hdr == hdr then
		return failure.reason
	end
	state.failure = nil
	if not state.read or w ~= state.width or h ~= state.height or hdr ~= state.hdr then
		M.release()
		local ok, err = pcall(allocate, w, h, hdr)
		if not ok then
			state.failure = { w = w, h = h, hdr = hdr, reason = "TAA allocation failed: " .. tostring(err) }
			return state.failure.reason
		end
	end
	state.motion_reason = configure_motion(context)
	local ok, err
	if state.motion then
		ok, err = native.submit_fullscreen("/drp/features/aa/resolve_motion.materialc")
		if not ok then
			state.motion_failure = "motion resolve unavailable: " .. tostring(err)
			state.motion_reason = state.motion_failure
			release_motion()
		end
	end
	if not ok then ok, err = native.submit_fullscreen("/drp/features/aa/resolve.materialc") end
	if ok and not hdr then ok, err = native.submit_fullscreen("/drp/features/aa/present.materialc") end
	if not ok then return "TAA submission failed: " .. tostring(err) end
	if quality ~= state.quality or context.transition or (context.dt or 0) > 0.25 then M.reset() end
	state.quality = quality
	state.source = outputs.linear_target or state.scene
end

local function camera_cut(camera, frame)
	local old = state.previous
	if not old or old.frame + 1 ~= frame or old.component ~= camera.component then return true end
	local p, q = camera.projection, old.projection
	if p.m00 ~= q.m00 or p.m11 ~= q.m11 or p.m22 ~= q.m22 or p.m23 ~= q.m23
		or p.m02 ~= q.m02 or p.m12 ~= q.m12 or p.m03 ~= q.m03 or p.m13 ~= q.m13 then return true end
	local relative = old.view * vmath.inv(camera.view)
	return relative.m00 + relative.m11 + relative.m22 < 2.7
		or relative.m03^2 + relative.m13^2 + relative.m23^2 > 4
end

function M.configure_scene(context, pass)
	local camera, hdr = context.camera, state.hdr
	if pass.display_target ~= nil or (hdr and (not pass.linear_output or pass.target ~= state.source))
		or (not hdr and (pass.linear_output or pass.target ~= render.RENDER_TARGET_DEFAULT)) then
		M.reset()
		return "custom scene output"
	end
	if camera_cut(camera, context.frame) then M.reset() end
	local sequence = sequences[state.quality]
	state.index = state.index % #sequence + 1
	local offset = sequence[state.index]
	local dx, dy = offset[1] / state.width, offset[2] / state.height
	local shift = vmath.matrix4()
	shift.m03, shift.m13 = 2 * dx, 2 * dy
	local p = camera.projection
	pass.projection = shift * p
	if not state.motion_reason then
		state.motion_constants.motion_projection = p
		state.motion_constants.motion_previous_view = state.previous and state.previous.view or camera.view
	end
	local vp = p * camera.view
	local constants = state.constants
	constants.taa_reprojection = state.previous and state.previous.vp * vmath.inv(vp) or vmath.matrix4()
	constants.taa_projection = vmath.vector4(p.m22, p.m23, p.m32, p.m33)
	constants.taa_viewport = vmath.vector4(1 / state.width, 1 / state.height, dx, dy)
	local weight = state.age / (state.age + 1)
	constants.taa_settings = vmath.vector4(weight, hdr and 1 or 0, 1 - 1 / #sequence, state.quality == "ultra" and 1 or 0)
	state.current = { frame = context.frame, component = camera.component, view = camera.view, projection = p, vp = vp }
	state.pass = pass
	pass.target = state.source
end

local function draw(name, predicate, constants)
	render.enable_material(name)
	render.draw(predicate, { constants = constants })
	render.disable_material()
end

local function render_motion(context, pass)
	render.set_camera()
	render.set_view(context.camera.view)
	render.set_projection(pass.projection)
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
	render.disable_material()
end

function M.resolve_scene(context, pass)
	if state.pass ~= pass or not pass.rendered or pass.target ~= state.source or state.produced then return end
	if not state.motion_reason then render_motion(context, pass) end
	render.set_camera()
	render.set_view(vmath.matrix4())
	render.set_projection(vmath.matrix4())
	render.set_viewport(0, 0, state.width, state.height)
	render.disable_state(graphics.STATE_DEPTH_TEST)
	render.disable_state(graphics.STATE_STENCIL_TEST)
	render.disable_state(graphics.STATE_CULL_FACE)
	render.disable_state(graphics.STATE_BLEND)
	render.set_depth_mask(false)
	render.set_color_mask(true, true, true, true)
	render.set_render_target(state.write)
	render.enable_texture("taa_color", state.source, graphics.BUFFER_TYPE_COLOR0_BIT)
	render.enable_texture("taa_depth", state.source, graphics.BUFFER_TYPE_DEPTH_BIT)
	-- Avoid even binding an undefined texture on seed frames.
	render.enable_texture("taa_history", state.previous and state.read or state.source, graphics.BUFFER_TYPE_COLOR0_BIT)
	if not state.motion_reason then
		render.enable_texture("taa_motion", state.motion, graphics.BUFFER_TYPE_COLOR0_BIT)
		draw("drp_taa_resolve_motion", state.resolve_motion, state.constants)
		render.disable_texture("taa_motion")
	else
		draw("drp_taa_resolve", state.resolve, state.constants)
	end
	render.disable_texture("taa_history")
	render.disable_texture("taa_depth")
	render.disable_texture("taa_color")
	pass.resolved_color = state.write
	if not state.hdr then
		render.set_render_target(render.RENDER_TARGET_DEFAULT)
		render.enable_texture("taa_history", state.write, graphics.BUFFER_TYPE_COLOR0_BIT)
		render.enable_texture("taa_color", state.source, graphics.BUFFER_TYPE_COLOR0_BIT)
		draw("drp_taa_present", state.present)
		render.disable_texture("taa_color")
		render.disable_texture("taa_history")
	end
	state.read, state.write = state.write, state.read
	state.produced, state.previous = context.frame, state.current
	state.age = math.min(state.age + 1, 31)
end

function M.get_motion_source(context, dilated)
	if state.motion_reason then return nil, state.motion_reason end
	if state.produced ~= context.frame or not state.motion then return nil, "motion vectors did not run" end
	return { target = state.motion, attachment = graphics.BUFFER_TYPE_COLOR0_BIT,
		width = state.width, height = state.height, mode = dilated and "motion_dilated" or "motion",
		depth_target = dilated and state.source or nil, ultra = state.quality == "ultra" }
end

function M.diagnostics()
	local pixels = state.width * state.height
	local bytes = pixels * (state.hdr and 16 or 24)
	if state.motion then bytes = bytes + pixels * 12 end
	local count = math.min(state.age, #sequences[state.quality])
	return {
		enabled = true, available = state.produced ~= nil, method = state.produced and "taa" or "off",
		quality = state.quality, target_bytes = bytes, width = state.width, height = state.height,
		motion_vectors = state.produced ~= nil and not state.motion_reason, motion_reason = state.motion_reason,
		history_samples = count, debug_note = ("TAA  |  %dx%d  |  %.1f MiB  |  %d-frame cycle  |  %s")
			:format(state.width, state.height, bytes / 1048576, #sequences[state.quality],
				state.motion_reason and "camera only" or "motion vectors"),
	}
end

return M
