local native = require("drp.internal.native")
local post = require("drp.internal.post")
local M = {}

-- Reserve before the first geometry draw. The pool pins the result through
-- the scene and debug views, and trims it when contacts are disabled.
function M.reserve(context)
	local w, h = context.viewport.width, context.viewport.height
	if w < 1 or h < 1 or (context.debug and context.debug.bypass_post) then return nil, "view unavailable" end
	local entry, reason = post.acquire(w, h, graphics.TEXTURE_FORMAT_RGBA)
	if not entry then return nil, reason end
	local ok, err = native.submit_fullscreen("/drp/features/shadows/contacts.materialc")
	if not ok then
		post.cancel(entry)
		return nil, err or "contact submission failed"
	end
	return entry
end

local function source(view, job)
	if not job then return vmath.vector4(0) end
	local light = job.light
	if job.directional then
		local d = light.direction
		return view * vmath.vector4(-d[1], -d[2], -d[3], 0)
	end
	local p = light.position
	local v = view * vmath.vector4(p[1], p[2], p[3], 1)
	v.w = light.range
	return v
end

function M.draw(context, frame, cfg, predicate, entry)
	local camera, maps = context.camera, frame["shadow.maps"]
	if not maps then return nil, "no visible shadow lights" end
	local depth, ao = frame["scene.linear_depth"], frame["ao.filtered"]
	if not depth or depth.frame ~= context.frame or depth.camera ~= camera.component
		or depth.width ~= entry.width or depth.height ~= entry.height then
		return nil, frame.depth_error or "scene depth unavailable"
	end

	local jobs = maps.jobs
	local count = math.min(cfg.contact_lights, #jobs)
	local constants = render.constant_buffer()
	constants.contact_inverse = vmath.inv(camera.projection)
	constants.contact_projection = camera.projection
	constants.contact_screen = vmath.vector4(entry.width, entry.height, count, ao and 1 or 0)
	constants.contact_trace = vmath.vector4(cfg.contact_length, cfg.contact_thickness, cfg.contact_strength, cfg.contact_steps)
	constants.contact_light0 = source(camera.view, jobs[1])
	constants.contact_light1 = source(camera.view, count >= 2 and jobs[2])
	constants.contact_light2 = source(camera.view, count >= 3 and jobs[3])

	post.fullscreen()
	render.set_render_target(entry.target)
	render.set_viewport(0, 0, entry.width, entry.height)
	render.enable_texture("drp_scene_depth", depth.target, graphics.BUFFER_TYPE_COLOR0_BIT)
	render.enable_texture("contact_ao", ao or depth.target, graphics.BUFFER_TYPE_COLOR0_BIT)
	render.enable_material("drp_shadow_contacts")
	render.draw(predicate, { constants = constants })
	render.disable_material()
	render.disable_texture("contact_ao")
	render.disable_texture("drp_scene_depth")
	render.set_render_target(render.RENDER_TARGET_DEFAULT)
	return { target = entry.target, width = entry.width, height = entry.height, count = count }
end

return M
