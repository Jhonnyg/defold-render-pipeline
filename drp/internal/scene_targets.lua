-- Color and hardware depth are attachments of one Defold render target.
-- The graph owns both. Features may request sampling before the first draw.
local M = {}
local entries = {}

local function destroy(entry)
	if entry and entry.target then
		render.set_render_target(render.RENDER_TARGET_DEFAULT)
		render.delete_render_target(entry.target)
	end
end

function M.begin_frame()
	for _, entry in pairs(entries) do entry.used = false end
end

function M.acquire(context, linear, sampled)
	local caps = context.capabilities or {}
	local supported = (caps.features or {}).sampleable_depth
	local request = sampled == true and render.TEXTURE_BIT ~= nil
		and supported ~= false and (not caps.strict or supported == true)
	local w, h = context.viewport.width, context.viewport.height
	-- Keep existing backend labels so GPU captures remain comparable.
	local name = linear and "drp_hdr_scene" or "drp_taa_scene"
	local entry = entries[name]
	if entry and entry.width == w and entry.height == h and
		(entry.requested == request or entry.sampleable == request) and
		(not context.transition or entry.target) then
		entry.used, entry.requested = true, request
		return entry.target, entry.sampleable, entry.reason
	end
	destroy(entry)
	entry = { width = w, height = h, requested = request, used = true }
	entries[name] = entry
	local depth = { format = graphics.TEXTURE_FORMAT_DEPTH, width = w, height = h }
	if request then
		depth.flags = render.TEXTURE_BIT
		depth.min_filter = graphics.TEXTURE_FILTER_NEAREST
		depth.mag_filter = graphics.TEXTURE_FILTER_NEAREST
		depth.u_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE
		depth.v_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE
	end
	local attachments = {
		[graphics.BUFFER_TYPE_DEPTH_BIT] = depth,
		[graphics.BUFFER_TYPE_COLOR0_BIT] = {
			format = linear and graphics.TEXTURE_FORMAT_RGBA16F or graphics.TEXTURE_FORMAT_RGBA,
			width = w, height = h, flags = render.TEXTURE_BIT,
			min_filter = graphics.TEXTURE_FILTER_LINEAR, mag_filter = graphics.TEXTURE_FILTER_LINEAR,
			u_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE, v_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE,
		},
	}
	local ok, target = pcall(render.render_target, name, attachments)
	if linear and request and (not ok or not target) then
		-- Preserve HDR and every effect which works without depth sampling.
		depth.flags = nil
		ok, target = pcall(render.render_target, name, attachments)
	end
	if not ok or not target then
		entry.reason = "target allocation failed: " .. tostring(target)
	else
		entry.target, entry.sampleable = target, depth.flags ~= nil
	end
	return entry.target, entry.sampleable, entry.reason
end

function M.trim()
	for name, entry in pairs(entries) do
		if not entry.used then
			destroy(entry)
			entries[name] = nil
		end
	end
end

function M.finalize()
	M.begin_frame()
	M.trim()
end

return M
