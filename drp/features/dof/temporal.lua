-- Persistent, half-resolution DoF history. Each bank owns two independent
-- premultiplied layers and a shared guide with their surface depths and CoCs.
local frame_camera = require("drp.internal.camera")
local post = require("drp.internal.post")
local M = {}
local history, failure

function M.reset()
	if history then history.previous, history.age = nil, 0 end
end

function M.release()
	failure = nil
	if not history then return end
	render.set_render_target(render.RENDER_TARGET_DEFAULT)
	for _, bank in ipairs({ history.read, history.write }) do
		for _, entry in pairs(bank) do render.delete_render_target(entry.target) end
	end
	history = nil
end

function M.reserve(context, foreground)
	local w, h = context.viewport.width, context.viewport.height
	local cached = failure or history
	if cached and (cached.width ~= w or cached.height ~= h or cached.foreground ~= foreground) then
		M.release()
	end
	if failure then return nil, failure.reason end
	if history then return history end
	local width, height = math.ceil(w / 2), math.ceil(h / 2)
	history = { width = w, height = h, foreground = foreground, age = 0, bytes = 0, read = {}, write = {} }
	for index, bank in ipairs({ history.read, history.write }) do
		for _, key in ipairs({ "guide", "far", "near" }) do
			if foreground or key ~= "near" then
				local target, reason = post.create_color("drp_dof_" .. key .. index, width, height,
					graphics.TEXTURE_FORMAT_RGBA16F)
				if not target then
					M.release()
					failure = { width = w, height = h, foreground = foreground, reason = reason }
					return nil, reason
				end
				bank[key] = target
				history.bytes = history.bytes + width * height * 8
			end
		end
	end
	return history
end

local function discontinuity(old, lens, motion, jittered)
	-- Small focus pulls remain continuous. The shader checks the actual
	-- change in blur in each footprint, including changes of field sign.
	return old.motion ~= motion or old.jittered ~= jittered or old.background ~= lens.background
		or old.sensor_width ~= lens.sensor_width or old.radius ~= lens.radius
		or math.abs(old.focus / lens.focus_distance - 1) > 0.1
		or math.abs(old.aperture / lens.aperture - 1) > 0.2
end

function M.start(context, pass, lens, motion)
	local camera, old = context.camera, history.previous
	local p = camera.projection
	local jittered = pass.jitter_x ~= nil
	if frame_camera.is_cut(camera, context.frame, old) or frame_camera.profile_changed(context.transition)
		or (context.dt or 0) > 0.25 or discontinuity(old, lens, motion, jittered) then
		M.reset()
		old = nil
	end
	local current = frame_camera.history(camera, context.frame)
	current.x, current.y = pass.jitter_x or 0, pass.jitter_y or 0
	current.motion, current.jittered, current.background = motion, jittered, lens.background
	current.focus, current.aperture = lens.focus_distance, lens.aperture
	current.sensor_width, current.radius = lens.sensor_width, lens.radius
	history.current = current
	history.reprojection = old and old.vp * vmath.inv(current.vp) or vmath.matrix4()
	history.jitter = vmath.vector4(current.x, current.y, old and old.x or 0, old and old.y or 0)
	history.viewport = vmath.vector4(history.width, history.height, p.m22, p.m23)
	history.weight = math.min(history.age / (history.age + 1), 0.875)
end

-- Publish only after the composite. A skipped frame cannot advance history.
function M.commit()
	history.previous = history.current
	history.read, history.write = history.write, history.read
	history.age = math.min(history.age + 1, 8)
end

return M
