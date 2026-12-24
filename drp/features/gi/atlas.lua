-- Unpack the existing relight buffer once so the sampler can filter it.
-- Six guarded faces per row, three roughness levels per probe. Emissive
-- scenes add three rows of radiance and one row of source data per probe.
local native = require("drp.internal.native")
local M = {}
local target, predicate, width, height, base_height, options, last_gain

function M.release()
	if target then render.delete_render_target(target) end
	target, height, options, last_gain = nil, nil, nil, nil
end

function M.prepare(data)
	if not native.is_fullscreen_available() then return false end
	-- Stack two rows of three faces per polished level below the
	-- original six-wide rows. Keep a single sampler for all levels.
	local side = data.polished_side or 0
	local tile = side > 0 and side + 2 or 0
	local base = 18 * data.probes * (data.probe_emission and 7 or 3)
	local rows = base + 2 * tile * (data.polished_levels or 2 * data.probes)
	local columns = math.max(108, 3 * tile)
	if height and (columns ~= width or rows ~= height or base_height ~= base) then M.release() end
	if not height then
		width, height, base_height = columns, rows, base
		local ok, handle = pcall(render.render_target, "drp_probe_atlas", {
			[graphics.BUFFER_TYPE_COLOR0_BIT] = {
				format = graphics.TEXTURE_FORMAT_RGBA16F, width = width, height = height,
				min_filter = graphics.TEXTURE_FILTER_LINEAR, mag_filter = graphics.TEXTURE_FILTER_LINEAR,
				u_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE, v_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE,
				flags = render.TEXTURE_BIT,
			},
		})
		if not ok or not handle then return false end
		target = handle
		options = { constants = render.constant_buffer() }
		predicate = render.predicate({ "drp_gi_probe_atlas" })
	end
	if not target then return false end
	return native.submit_fullscreen("/drp/features/gi/atlas.materialc")
end

-- Polished emission is combined when writing the atlas. A gain change
-- only needs a new atlas draw, even when reusing the probe lighting.
function M.refresh(relit, gain)
	if last_gain ~= gain then
		last_gain = gain
		options.constants.gi_atlas_params = vmath.vector4(width, height, base_height, gain)
		return true
	end
	return relit
end

function M.attach(pass, selection_offset)
	pass.textures[#pass.textures + 1] = {
		sampler = "gi_atlas", target = target, attachment = graphics.BUFFER_TYPE_COLOR0_BIT,
	}
	-- Atlas-only programs fix depth mode at 3. Use x for the optional
	-- RPL-relative grid offset, always small enough for exact float storage.
	pass.constants.gi_depth_options = vmath.vector4(selection_offset or 3, 1/height, 1/width, base_height)
end

function M.draw()
	render.set_camera()
	render.set_view(vmath.matrix4())
	render.set_projection(vmath.matrix4())
	render.set_render_target(target)
	render.set_viewport(0, 0, width, height)
	render.disable_state(graphics.STATE_DEPTH_TEST)
	render.disable_state(graphics.STATE_BLEND)
	render.disable_state(graphics.STATE_CULL_FACE)
	render.enable_material("drp_gi_probe_atlas")
	render.draw(predicate, options)
	render.disable_material()
end

function M.bytes()
	return target and width*height*8 or 0
end

return M
