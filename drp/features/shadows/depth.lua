-- Shared depth pass for camera cascades, local lights and world-space GI.
-- Color stores linear light depth. Hardware depth is scratch for this draw.
local M = {}

function M.target(name, size)
	return assert(render.render_target(name, {
		[graphics.BUFFER_TYPE_COLOR0_BIT] = {
			format = graphics.TEXTURE_FORMAT_R32F or graphics.TEXTURE_FORMAT_RGBA32F,
			width = size, height = size,
			min_filter = graphics.TEXTURE_FILTER_NEAREST, mag_filter = graphics.TEXTURE_FILTER_NEAREST,
			u_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE, v_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE,
			flags = render.TEXTURE_BIT,
		},
		[graphics.BUFFER_TYPE_DEPTH_BIT] = {
			format = graphics.TEXTURE_FORMAT_DEPTH, width = size, height = size,
		},
	}), "cannot create " .. name)
end

function M.new(prefix)
	return {
		opaque = render.predicate({ "drp_cluster_opaque" }),
		model = render.predicate({ "model" }),
		moving = render.predicate({ "drp_cluster_moving" }),
		mask = render.predicate({ "drp_cluster_mask" }),
		skinned = render.predicate({ "drp_gi_receiver_skinned" }),
		opaque_material = prefix .. "opaque", mask_material = prefix .. "mask",
		skinned_material = prefix .. "skinned",
		clear = {
			[graphics.BUFFER_TYPE_COLOR0_BIT] = vmath.vector4(1, 1, 1, 1),
			[graphics.BUFFER_TYPE_DEPTH_BIT] = 1,
		},
		options = { transient = { graphics.BUFFER_TYPE_DEPTH_BIT } },
	}
end

function M.begin(pass, target, preserve)
	render.set_render_target(target, pass.options)
	render.set_camera()
	render.disable_state(graphics.STATE_BLEND)
	render.disable_state(graphics.STATE_STENCIL_TEST)
	render.disable_state(graphics.STATE_CULL_FACE)
	render.set_color_mask(true, true, true, true)
	render.enable_state(graphics.STATE_DEPTH_TEST)
	render.set_depth_mask(true)
	render.set_depth_func(graphics.COMPARE_FUNC_LEQUAL)
	if not preserve then render.clear(pass.clear) end
end

function M.draw(pass, options)
	render.enable_material(pass.opaque_material)
	render.draw(pass.opaque, options)
	render.draw(pass.model, options)
	render.draw(pass.moving, options)
	render.enable_material(pass.mask_material)
	render.draw(pass.mask, options)
	render.enable_material(pass.skinned_material)
	render.draw(pass.skinned, options)
	render.disable_material()
end

return M
