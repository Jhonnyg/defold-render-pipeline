-- Full-frame leases are pinned through debug draws. Scratch leases with
-- explicit lifetimes can share storage after the last scheduled reader.
local M = {}
local targets, serial = {}, 0

function M.begin_frame()
	for _, entry in ipairs(targets) do entry.leases = 0 end
end

-- Persistent targets use the same sampling configuration but are owned and
-- deleted by their feature. They must never be given to another frame's pool.
function M.create_color(name, width, height, format)
	local ok, target = pcall(render.render_target, name, {
		[graphics.BUFFER_TYPE_COLOR0_BIT] = {
			width = width, height = height, format = format, flags = render.TEXTURE_BIT,
			min_filter = graphics.TEXTURE_FILTER_LINEAR, mag_filter = graphics.TEXTURE_FILTER_LINEAR,
			u_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE, v_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE,
		},
	})
	if not ok or not target then return nil, "post target allocation failed: " .. tostring(target) end
	return { target = target, width = width, height = height, format = format }
end

function M.acquire(width, height, format, lifetime)
	for _, entry in ipairs(targets) do
		local reuse = entry.leases > 0 and lifetime and entry.last and entry.last < lifetime.first
		if (entry.leases == 0 or reuse) and entry.width == width and entry.height == height and entry.format == format then
			entry.leases, entry.last = entry.leases + 1, lifetime and lifetime.last
			return entry, nil, reuse
		end
	end
	serial = serial + 1
	local entry, err = M.create_color("drp_post_" .. serial, width, height, format)
	if not entry then return nil, err end
	entry.leases, entry.last = 1, lifetime and lifetime.last
	targets[#targets + 1] = entry
	return entry
end

-- Cancel only during preparation, before any commands reference this target.
function M.cancel(entry)
	entry.leases = entry.leases - 1
end

-- Trim once all features have reserved their targets. A resize, quality change
-- or disabled effect cannot leave a pool of unused sizes resident.
function M.trim()
	local unbound = false
	for index = #targets, 1, -1 do
		local entry = targets[index]
		if entry.leases == 0 then
			if not unbound then
				render.set_render_target(render.RENDER_TARGET_DEFAULT)
				unbound = true
			end
			render.delete_render_target(entry.target)
			table.remove(targets, index)
		end
	end
end

function M.finalize()
	M.begin_frame()
	M.trim()
	serial = 0
end

function M.fullscreen()
	render.set_camera()
	render.set_view(vmath.matrix4())
	render.set_projection(vmath.matrix4())
	render.disable_state(graphics.STATE_DEPTH_TEST)
	render.disable_state(graphics.STATE_STENCIL_TEST)
	render.disable_state(graphics.STATE_CULL_FACE)
	render.disable_state(graphics.STATE_BLEND)
	render.set_depth_mask(false)
	render.set_color_mask(true, true, true, true)
end

return M
