local M = {}

-- Depth reconstruction and scene shading must use the same camera for a frame.
-- Match Defold's existing last-enabled-camera selection in the clustered path.
function M.snapshot()
	if not _G.camera then
		return nil
	end

	local cameras = camera.get_cameras()
	for index = #cameras, 1, -1 do
		local component = cameras[index]
		if camera.get_enabled(component) then
			return {
				component = component,
				view = camera.get_view(component),
				projection = camera.get_projection(component),
				near = camera.get_near_z(component),
				far = camera.get_far_z(component),
			}
		end
	end
end

-- Temporal consumers keep their own last successful frame. Compare stable
-- projections so a subpixel sample offset never looks like a camera cut.
function M.is_cut(camera, frame, old)
	if not old or old.frame + 1 ~= frame or old.component ~= camera.component then return true end
	local p, q = camera.projection, old.projection
	if p.m00 ~= q.m00 or p.m11 ~= q.m11 or p.m22 ~= q.m22 or p.m23 ~= q.m23
		or p.m32 ~= q.m32 or p.m33 ~= q.m33
		or p.m02 ~= q.m02 or p.m12 ~= q.m12 or p.m03 ~= q.m03 or p.m13 ~= q.m13 then return true end
	local relative = old.view * vmath.inv(camera.view)
	return relative.m00 + relative.m11 + relative.m22 < 2.7
		or relative.m03^2 + relative.m13^2 + relative.m23^2 > 4
end

-- Live property edits also queue transitions. Preserve motion while a
-- shutter slider or an animated lens changes within the same quality tier.
function M.profile_changed(transition)
	return transition and (not transition.previous or not transition.current
		or transition.previous.effective ~= transition.current.effective)
end

function M.history(camera, frame)
	return { frame = frame, component = camera.component, view = camera.view,
		projection = camera.projection, vp = camera.projection * camera.view }
end

-- Reapply the same projection after an intermediate fullscreen or atlas draw.
function M.bind(context, pass)
	if pass.projection then
		-- An active camera component would replace our per-sample projection at draw time.
		render.set_camera()
		render.set_view(context.camera.view)
		render.set_projection(pass.projection)
		pass.frustum = pass.projection * context.camera.view
	else
		render.set_camera(context.camera.component, { use_frustum = true })
	end
end

return M
