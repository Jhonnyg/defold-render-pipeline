local frame_camera = require("drp.internal.camera")
local native = require("drp.internal.native")

local M = {}

local state = {
	render_available = false,
}

function M.initialize()
	state.render_available = _G.render ~= nil and _G.graphics ~= nil
		and _G.vmath ~= nil and _G.sys ~= nil
	if not state.render_available then
		return
	end

	state.opaque = render.predicate({ "drp_cluster_opaque" })
	state.moving = render.predicate({ "drp_cluster_moving" })
	state.skinned = render.predicate({ "drp_gi_receiver_skinned" })
	state.mask = render.predicate({ "drp_cluster_mask" })
	state.transparent = render.predicate({ "drp_cluster_transparent" })
	state.model = render.predicate({ "model" })
	state.clear = {
		[graphics.BUFFER_TYPE_COLOR0_BIT] = vmath.vector4(
			sys.get_config_number("render.clear_color_red", 0),
			sys.get_config_number("render.clear_color_green", 0),
			sys.get_config_number("render.clear_color_blue", 0),
			1
		),
		[graphics.BUFFER_TYPE_DEPTH_BIT] = 1,
		[graphics.BUFFER_TYPE_STENCIL_BIT] = 0,
	}
end

-- The pipeline owns this per-render pass. Features contribute output settings,
-- named textures/constants and storage bindings without owning scene draws.
-- See README.md for the stage order and the lifetime of these fields.
function M.create_pass(context)
	if not state.render_available or not context.camera then
		return nil
	end

	return {
		target = render.RENDER_TARGET_DEFAULT,
		linear_output = false,
		lighting_path = "forward",
		override_model_material = false,
		constants = render.constant_buffer(),
		textures = {},
		storage_buffers = {},
		rendered = false,
	}
end

function M.clear_background(context)
	local viewport = context.viewport
	if not state.render_available or not viewport or viewport.width <= 0 or viewport.height <= 0 then
		return
	end

	-- With no scene camera there is no scene pass to clear the backbuffer.
	-- Discard the previous scene/debug image before drawing the status overlay.
	render.set_render_target(render.RENDER_TARGET_DEFAULT)
	render.set_viewport(0, 0, viewport.width, viewport.height)
	render.set_color_mask(true, true, true, true)
	render.clear({ [graphics.BUFFER_TYPE_COLOR0_BIT] = state.clear[graphics.BUFFER_TYPE_COLOR0_BIT] })
end

function M.begin(context, pass)
	local viewport = context.viewport
	local width = viewport and viewport.width or render.get_window_width()
	local height = viewport and viewport.height or render.get_window_height()
	pass.constants.drp_output_settings = vmath.vector4(pass.linear_output and 1 or 0, 0, 0, 0)

	render.set_render_target(pass.target)
	render.set_viewport(0, 0, width, height)
	frame_camera.bind(context, pass)
	render.disable_material()
	-- Depth clears honor the write mask on several backends. The preceding
	-- frame's transparent/fullscreen pass leaves writes disabled.
	render.set_depth_mask(true)
	render.set_color_mask(true, true, true, true)
	render.disable_state(graphics.STATE_BLEND)
	render.disable_state(graphics.STATE_STENCIL_TEST)
	render.clear(pass.clear or state.clear)
	render.set_depth_func(graphics.COMPARE_FUNC_LEQUAL)
	render.enable_state(graphics.STATE_DEPTH_TEST)
end

local function bind_storage_buffers(pass)
	for _, binding in ipairs(pass.storage_buffers) do
		native.bind_storage_buffer(binding.handle, binding.set, binding.binding)
	end
end

local function draw_surface(pass, predicate, material, sort_order)
	if material then
		render.enable_material(material)
	end
	-- Native SSBO binding is immediate; render.draw queues a command. Reapply
	-- the same frame-stable bindings and keep them alive through execution.
	-- Different features must reserve distinct descriptor slots, not reassign
	-- the same slot between queued passes. Texture bindings below are queued.
	bind_storage_buffers(pass)
	render.draw(predicate, { constants = pass.constants, sort_order = sort_order, frustum = pass.frustum })
	if material then
		render.disable_material()
	end
end

-- All receiver types in the capture must agree on the attachment layout.
local function probe_material(pass, family)
	local prefix = pass.shadows and "drp_gi_shadowed_" or "drp_gi_"
	if pass.gi_receiver_effect and (family == "opaque" or family == "mask") then
		family = pass.gi_receiver_effect .. "_" .. family
	end
	if pass.gi_probe_half then return prefix .. "half_probe_" .. family end
	if pass.gi_rough then return prefix .. "rough_" .. family end
	if pass.gi_hybrid then return prefix .. "hybrid_" .. family end
	if pass.gi_diffuse_only then return prefix .. "diffuse_" .. family end
	if pass.gi_atlas_only then return prefix .. "atlas_" .. family end
	return prefix .. "probe_" .. family
end

local function draw_models(pass)
	-- Conventional opaque glTF models need the DRP material when scene inputs
	-- require its shading contract. The imported factors/textures stay intact.
	local material
	if pass.surface_gi then
		material = pass.gi_volume_models and (pass.shadows and "drp_gi_volume_shadowed_model" or "drp_gi_volume_model")
			or probe_material(pass, "model")
	elseif pass.shadows then
		material = "drp_shadowed_opaque"
	elseif pass.clustered_models then
		material = "drp_clustered_opaque"
	elseif pass.linear_output or pass.override_model_material then
		material = "drp_compat_opaque"
	end
	draw_surface(pass, state.model, material, render.SORT_FRONT_TO_BACK)
end

-- Use the same coverage, skinning and sidedness for linear depth and
-- hardware depth. The caller owns the target, camera and write masks.
function M.draw_depth(frustum)
	local options = { sort_order = render.SORT_FRONT_TO_BACK, frustum = frustum }
	render.enable_material("drp_gtao_depth_opaque")
	render.draw(state.opaque, options)
	render.draw(state.moving, options)
	render.draw(state.model, options)
	render.enable_material("drp_gtao_depth_skinned")
	render.draw(state.skinned, options)
	render.enable_material("drp_gtao_depth_mask")
	render.draw(state.mask, options)
	render.disable_material()
end

local function draw_scene(context, pass, opaque_only)
	if pass.gi_hybrid then pass.gi_hybrid.capture(pass.clear or state.clear) end
	render.disable_material()
	for _, binding in ipairs(pass.textures) do
		render.enable_texture(binding.sampler, binding.target, binding.attachment)
	end

	-- Prepare hooks may record conservative ranges without writing hardware
	-- depth. The shaded opaque/mask passes always establish real visibility.
	render.set_depth_func(graphics.COMPARE_FUNC_LEQUAL)
	render.set_depth_mask(true)
	render.set_color_mask(true, true, true, true)
	render.enable_state(graphics.STATE_DEPTH_TEST)
	render.disable_state(graphics.STATE_BLEND)
	-- glTF's fragment coverage helper enforces the material's doubleSided flag.
	render.disable_state(graphics.STATE_CULL_FACE)

	-- Prime the current attachment with the actual scene projection, including
	-- TAA jitter. GI captures need to see the background behind moving actors.
	if pass.prime_depth and not pass.surface_gi and not opaque_only then
		render.set_color_mask(false, false, false, false)
		M.draw_depth(pass.frustum)
		render.set_color_mask(true, true, true, true)
		pass.depth_primed = true
	end

	local clustered = pass.lighting_path == "clustered"
	local opaque_material = not clustered and "drp_compat_opaque" or nil
	local mask_material = not clustered and "drp_compat_mask" or nil
	if pass.surface_gi then
		opaque_material, mask_material = probe_material(pass, "opaque"), probe_material(pass, "mask")
	elseif pass.shadows then
		opaque_material, mask_material = "drp_shadowed_opaque", "drp_shadowed_mask"
	end
	local transparent_material = not clustered and "drp_compat_transparent"
		or (pass.shadows and "drp_shadowed_transparent" or nil)

	-- Retain the established ordering of both lighting paths, including model
	-- materials that use the built-in forward light loop in a clustered scene.
	if not clustered then
		draw_models(pass)
	end
	draw_surface(pass, state.opaque, opaque_material, render.SORT_FRONT_TO_BACK)
	draw_surface(pass, state.mask, mask_material, render.SORT_FRONT_TO_BACK)
	-- Capture the static scene once, while it still contains the surfaces
	-- obscured by rigid actors and skinned receivers.
	if pass.gi_background then
		draw_models(pass)
		pass.gi_hybrid.background(context, pass)
	end
	draw_surface(pass, state.moving, opaque_material, render.SORT_FRONT_TO_BACK)
	local skinned = pass.surface_gi and probe_material(pass, "skinned")
		or (pass.shadows and "drp_shadowed_skinned")
		or (pass.clustered_models and "drp_clustered_skinned" or nil)
	draw_surface(pass, state.skinned, skinned, render.SORT_FRONT_TO_BACK)
	if clustered and not pass.gi_background then
		draw_models(pass)
	end

	render.set_depth_mask(false)
	if pass.gi_hybrid then pass.gi_hybrid.composite(context, pass) end
	if not opaque_only then
		render.enable_state(graphics.STATE_BLEND)
		render.set_blend_func(graphics.BLEND_FACTOR_SRC_ALPHA, graphics.BLEND_FACTOR_ONE_MINUS_SRC_ALPHA)
		draw_surface(pass, state.transparent, transparent_material, render.SORT_BACK_TO_FRONT)
		render.disable_state(graphics.STATE_BLEND)
	end

	for index = #pass.textures, 1, -1 do
		render.disable_texture(pass.textures[index].sampler)
	end
	render.disable_state(graphics.STATE_DEPTH_TEST)
	render.set_depth_mask(false)
	pass.rendered = true
end

function M.render(context, pass)
	if pass.gi_atlas then
		bind_storage_buffers(pass)
		pass.gi_atlas.draw()
		-- The scene target was cleared in begin. Restore the camera and
		-- destination here without clearing a second time.
		frame_camera.bind(context, pass)
		if not pass.gi_hybrid then
			render.set_render_target(pass.target)
			render.set_viewport(0, 0, context.viewport.width, context.viewport.height)
		end
	end
	-- The optional source pass uses this frame's geometry and light buffers.
	-- Finish all writes before binding the resulting color texture for reading.
	if pass.reflection_passes then
		for _, stage in ipairs(pass.reflection_passes) do
			stage.projection = pass.projection
			M.begin(context, stage)
			draw_scene(context, stage, true)
		end
		M.begin(context, pass)
	end
	draw_scene(context, pass, false)
end

function M.finalize()
	state.render_available = false
	state.moving = nil
	state.opaque, state.mask, state.transparent, state.model, state.clear, state.skinned = nil, nil, nil, nil, nil, nil
end

return M
