-- Capture the polished receivers and the current frame's light during the
-- opaque draw. Trace and filter at half width and half height, then resolve
-- at full size to retain the original silhouettes.
local native = require("drp.internal.native")
local M = {}
local scene, hits, filtered, width, height, trace, blur, resolve
local rough_pass, rough_resolve, background, probe_only
local background_path = "/drp/features/gi/hybrid_background.materialc"
local rough_path = "/drp/features/gi/rough.materialc"
local rough_resolve_path = "/drp/features/gi/rough_resolve.materialc"
local blur_path = "/drp/features/gi/hybrid_blur.materialc"
local trace_path = "/drp/features/gi/hybrid_trace.materialc"
local resolve_path = "/drp/features/gi/hybrid_resolve.materialc"

-- A box lies outside a frustum plane only when its most positive corner
-- lies outside. Keep straddling and occluded boxes as possible receivers.
local function outside(box, plane)
	local x = plane.x >= 0 and box[4] or box[1]
	local y = plane.y >= 0 and box[5] or box[2]
	local z = plane.z >= 0 and box[6] or box[3]
	return x*plane.x + y*plane.y + z*plane.z + plane.w < -0.0001
end

function M.visible(camera, bounds)
	if not bounds then return true end
	if #bounds == 0 then return false end
	local m = camera.projection * camera.view
	local x = vmath.vector4(m.m00, m.m01, m.m02, m.m03)
	local y = vmath.vector4(m.m10, m.m11, m.m12, m.m13)
	local z = vmath.vector4(m.m20, m.m21, m.m22, m.m23)
	local w = vmath.vector4(m.m30, m.m31, m.m32, m.m33)
	local left, right, bottom, top, near, far = w+x, w-x, w+y, w-y, w+z, w-z
	for _, box in ipairs(bounds) do
		if not (outside(box, left) or outside(box, right) or outside(box, bottom)
			or outside(box, top) or outside(box, near) or outside(box, far)) then return true end
	end
	return false
end

function M.release()
	if scene then
		render.set_render_target(render.RENDER_TARGET_DEFAULT)
		render.delete_render_target(scene)
	end
	if hits then render.delete_render_target(hits) end
	if filtered then render.delete_render_target(filtered) end
	probe_only = false
	scene, hits, filtered, width, height, M.reason = nil, nil, nil, nil, nil, nil
end

local function attachment(format, w, h, filter)
	filter = filter or graphics.TEXTURE_FILTER_NEAREST
	return {
		format = format, width = w, height = h,
		min_filter = filter, mag_filter = filter, flags = render.TEXTURE_BIT,
		u_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE, v_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE,
	}
end

local function allocate(w, h, only)
	local fp = graphics.TEXTURE_FORMAT_RGBA16F
	local rgba = graphics.TEXTURE_FORMAT_RGBA
	local layers = {
		[graphics.BUFFER_TYPE_COLOR0_BIT] = attachment(rgba,w,h),
		[graphics.BUFFER_TYPE_DEPTH_BIT] = attachment(graphics.TEXTURE_FORMAT_DEPTH,w,h),
	}
	-- Probe-only receivers skip the separate SSR source radiance.
	if only then
		layers[graphics.BUFFER_TYPE_COLOR1_BIT] = attachment(fp,w,h)
		layers[graphics.BUFFER_TYPE_COLOR2_BIT] = attachment(rgba,w,h)
	else
		layers[graphics.BUFFER_TYPE_COLOR1_BIT] = attachment(rgba,w,h)
		layers[graphics.BUFFER_TYPE_COLOR2_BIT] = attachment(fp,w,h)
		layers[graphics.BUFFER_TYPE_COLOR3_BIT] = attachment(rgba,w,h)
	end
	scene = assert(render.render_target("drp_gi_layers", layers))
	hits = assert(render.render_target("drp_gi_half_hits", {
		[graphics.BUFFER_TYPE_COLOR0_BIT] = attachment(fp,math.ceil(w/2),math.ceil(h/2),graphics.TEXTURE_FILTER_LINEAR),
	}))
	if only then return end
	filtered = assert(render.render_target("drp_gi_half_blur", {
		[graphics.BUFFER_TYPE_COLOR0_BIT] = attachment(fp,math.ceil(w/2),math.ceil(h/2),graphics.TEXTURE_FILTER_LINEAR),
	}))
	blur = render.predicate({ "drp_gi_hybrid_blur" })
	trace = render.predicate({ "drp_gi_hybrid_trace" })
	resolve = render.predicate({ "drp_gi_hybrid_resolve" })
end

-- Payload only. Assume 32-bit depth and exclude backend alignment.
function M.target_bytes(only)
	if not scene or only ~= probe_only then return 0 end
	if only then return 20*width*height + 8*math.ceil(width/2)*math.ceil(height/2) end
	return 24*width*height + 16*math.ceil(width/2)*math.ceil(height/2)
end

function M.prepare(context, rough, only)
	only = only or false
	local caps = context.capabilities
	local limit = caps.limits and caps.limits.max_color_attachments
	if caps.features.multiple_render_targets == false or caps.features.sampleable_depth == false
		or (limit and limit > 0 and limit < (only and 3 or 4)) or not native.is_fullscreen_available() then
		M.reason = "requires MRT, depth texture and fullscreen support"
		return false
	end
	if not context.viewport then return false end
	local w, h = context.viewport.width, context.viewport.height
	if w < 1 or h < 1 then return false end
	if w ~= width or h ~= height or only ~= probe_only then
		M.release()
		local ok, err = pcall(allocate,w,h,only)
		if not ok then
			M.release()
			M.reason = "allocation failed"
			print("DRP half-resolution reflections unavailable: " .. tostring(err))
		end
		width, height, probe_only = w, h, only
	end
	if not hits then return false end
	-- The rough pass can reuse the hit target once the blur has read it.
	if rough and not rough_pass then
		rough_pass = render.predicate({ "drp_gi_rough" })
		rough_resolve = render.predicate({ "drp_gi_rough_resolve" })
	end
	if (not only and (not native.submit_fullscreen(trace_path) or not native.submit_fullscreen(blur_path)))
		or (rough and not native.submit_fullscreen(rough_path))
		or not native.submit_fullscreen(rough and rough_resolve_path or resolve_path) then
		M.reason = "fullscreen submission failed"
		return false
	end
	M.reason = nil
	return true
end

function M.capture(clear)
	render.set_render_target(scene)
	render.set_viewport(0,0,width,height)
	render.set_depth_mask(true)
	render.set_color_mask(true,true,true,true)
	render.disable_state(graphics.STATE_STENCIL_TEST)
	-- Defold shares the clear color across attachments. Keep the scene
	-- background in RGB. Clear depth distinguishes it from encoded HDR.
	local background = clear[graphics.BUFFER_TYPE_COLOR0_BIT]
	render.clear({
		[graphics.BUFFER_TYPE_COLOR0_BIT] = vmath.vector4(background.x, background.y, background.z, 0),
		[graphics.BUFFER_TYPE_DEPTH_BIT] = 1,
	})
end

function M.prepare_background()
	if not background then background = render.predicate({ "drp_gi_hybrid_background" }) end
	return native.submit_fullscreen(background_path) and true or false
end

-- The blur target is idle until the trace finishes. Reuse its RGBA16F
-- texels for the static radiance and linear view depth, then overwrite them.
function M.background(context)
	render.set_camera()
	render.set_depth_mask(false)
	render.disable_state(graphics.STATE_DEPTH_TEST)
	render.set_render_target(filtered)
	render.set_viewport(0,0,math.ceil(width/2),math.ceil(height/2))
	render.enable_texture("gi_z",scene,graphics.BUFFER_TYPE_DEPTH_BIT)
	render.enable_texture("gi_radiance",scene,graphics.BUFFER_TYPE_COLOR1_BIT)
	render.enable_material("drp_gi_hybrid_background")
	local constants = render.constant_buffer()
	constants.drp_ao_projection = context.camera.projection
	render.draw(background,{ constants = constants })
	render.disable_material()
	render.disable_texture("gi_radiance")
	render.disable_texture("gi_z")
	-- Preserve both opaque color and depth on return to the same MRT.
	render.set_render_target(scene)
	render.set_viewport(0,0,width,height)
	render.set_camera(context.camera.component,{ use_frustum = true })
	render.set_depth_mask(true)
	render.enable_state(graphics.STATE_DEPTH_TEST)
end

function M.composite(context, pass)
	local camera = context.camera
	local constants = render.constant_buffer()
	local gain = pass.linear_output and -1 or 0
	if pass.constants.gi_settings.y == 4 then gain = pass.constants.gi_gloss.y end
	constants.gi_screen = vmath.vector4(gain,1/width,1/height,camera.near)
	constants.drp_ao_projection = camera.projection
	local rough = pass.gi_rough_resolution
	constants.gi_trace_scale = vmath.vector4(rough and 1 or 0.5, pass.gi_background and 1 or 0, pass.gi_feather and 1 or 0, 0)
	if rough then
		-- Thresholds outside [0,1] select a uniform rate for every rough pixel.
		local threshold = rough == "half" and 2 or (rough == "adaptive" and 0.80 or 0)
		constants.gi_rough_grid = vmath.vector4(math.ceil(width/2), math.ceil(height/2), rough == "half" and 0 or 1, threshold)
		constants.gi_camera_world = vmath.inv(camera.view)
		constants.gi_probe_sky = pass.constants.gi_probe_sky
		constants.gi_gloss = pass.constants.gi_gloss
		constants.gi_depth_options = pass.constants.gi_depth_options
	end
	render.set_camera()
	render.set_view(vmath.matrix4())
	render.set_projection(vmath.matrix4())
	render.disable_state(graphics.STATE_DEPTH_TEST)
	render.disable_state(graphics.STATE_CULL_FACE)
	render.disable_state(graphics.STATE_BLEND)
	render.set_render_target(hits)
	render.set_viewport(0,0,math.ceil(width/2),math.ceil(height/2))
	render.enable_texture("gi_z",scene,graphics.BUFFER_TYPE_DEPTH_BIT)
	render.enable_texture("gi_normal",scene,probe_only and graphics.BUFFER_TYPE_COLOR2_BIT or graphics.BUFFER_TYPE_COLOR3_BIT)
	if not probe_only then
		render.enable_texture("gi_radiance",scene,graphics.BUFFER_TYPE_COLOR1_BIT)
		render.enable_texture("gi_background",pass.gi_background and filtered or scene,graphics.BUFFER_TYPE_COLOR0_BIT)
		render.enable_material("drp_gi_hybrid_trace")
		render.draw(trace,{ constants = constants })
		render.disable_material()
		render.disable_texture("gi_radiance")
		render.disable_texture("gi_background")
		render.set_render_target(filtered)
		render.set_viewport(0,0,math.ceil(width/2),math.ceil(height/2))
		render.enable_texture("gi_hits",hits,graphics.BUFFER_TYPE_COLOR0_BIT)
		render.enable_material("drp_gi_hybrid_blur")
		render.draw(blur,{ constants = constants })
		render.disable_material()
		render.disable_texture("gi_hits")
	end
	if rough then
		if not probe_only then
			-- The filtered hits survive while the rough pass reuses the trace target.
			render.set_render_target(hits)
			render.set_viewport(0,0,math.ceil(width/2),math.ceil(height/2))
		end
		render.enable_material("drp_gi_rough")
		render.draw(rough_pass,{ constants = constants })
		render.disable_material()
	end
	render.set_render_target(pass.target)
	render.set_viewport(0,0,width,height)
	render.set_depth_mask(true)
	render.enable_state(graphics.STATE_DEPTH_TEST)
	render.set_depth_func(graphics.COMPARE_FUNC_ALWAYS)
	render.enable_texture("gi_hits",filtered or hits,graphics.BUFFER_TYPE_COLOR0_BIT)
	render.enable_texture("gi_probe",scene,probe_only and graphics.BUFFER_TYPE_COLOR1_BIT or graphics.BUFFER_TYPE_COLOR2_BIT)
	render.enable_texture("gi_source",scene,graphics.BUFFER_TYPE_COLOR0_BIT)
	if rough then render.enable_texture("gi_rough",hits,graphics.BUFFER_TYPE_COLOR0_BIT) end
	render.enable_material(rough and "drp_gi_rough_resolve" or "drp_gi_hybrid_resolve")
	render.draw(rough and rough_resolve or resolve,{ constants = constants })
	render.disable_material()
	if rough then render.disable_texture("gi_rough") end
	for _, name in ipairs({"gi_z","gi_hits","gi_normal","gi_probe","gi_source"}) do
		render.disable_texture(name)
	end
	render.set_depth_func(graphics.COMPARE_FUNC_LEQUAL)
	render.set_depth_mask(false)
	render.set_camera(camera.component,{ use_frustum = true })
end

return M
