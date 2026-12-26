-- Opaque/masked view-space depth. This unjittered R32F prepass is distinct
-- from the scene's device depth attachment, which can include TAA jitter.
local M = {}
local state = {}

local function release()
	if state.depth_target then
		render.set_render_target(render.RENDER_TARGET_DEFAULT)
		render.delete_render_target(state.depth_target)
	end
	state = {}
end

function M.begin_frame(needed)
	state.needed = needed
	if not needed and (state.depth_target or state.failure) then release() end
end

local function create_target(name, width, height, format)
	local attachments = {
		[graphics.BUFFER_TYPE_COLOR0_BIT] = {
			format = format,
			width = width,
			height = height,
			min_filter = graphics.TEXTURE_FILTER_NEAREST,
			mag_filter = graphics.TEXTURE_FILTER_NEAREST,
			u_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE,
			v_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE,
			flags = render.TEXTURE_BIT,
		},
	}
	attachments[graphics.BUFFER_TYPE_DEPTH_BIT] = {
		format = graphics.TEXTURE_FORMAT_DEPTH,
		width = width,
		height = height,
	}
	local ok, target = pcall(render.render_target, name, attachments)
	if not ok or not target then
		return nil, tostring(target)
	end
	return target
end

local function render_depth(camera)
	render.set_render_target(state.depth_target)
	render.set_viewport(0, 0, state.width, state.height)
	render.set_camera(camera.component, { use_frustum = true })
	render.disable_state(graphics.STATE_STENCIL_TEST)
	render.disable_state(graphics.STATE_BLEND)
	render.disable_state(graphics.STATE_CULL_FACE)
	render.enable_state(graphics.STATE_DEPTH_TEST)
	render.set_depth_func(graphics.COMPARE_FUNC_LEQUAL)
	render.set_depth_mask(true)
	render.set_color_mask(true, true, true, true)
	render.clear(state.clear)

	-- The glTF coverage test preserves alpha cutoff and double-sided materials.
	-- Transparent surfaces do not belong in a single-layer depth representation.
	render.enable_material("drp_gtao_depth_opaque")
	render.draw(state.opaque, { sort_order = render.SORT_FRONT_TO_BACK })
	render.draw(state.moving, { sort_order = render.SORT_FRONT_TO_BACK })
	render.draw(state.model, { sort_order = render.SORT_FRONT_TO_BACK })
	render.enable_material("drp_gtao_depth_mask")
	render.draw(state.mask, { sort_order = render.SORT_FRONT_TO_BACK })
	render.disable_material()
end

local function execute(context, _, frame)
	if not state.needed then return end
	local camera, caps = context.camera, context.capabilities or {}
	local viewport = context.viewport or {}
	local width, height = viewport.width or 0, viewport.height or 0
	local supported = (caps.features or {}).float_render_targets
	if not camera or not camera.component or not camera.view or not camera.projection
		or not camera.near or not camera.far or camera.near <= 0 or camera.far <= camera.near
		or not _G.render or not _G.graphics or not _G.vmath or not graphics.TEXTURE_FORMAT_R32F
		or width < 1 or height < 1 or (caps.strict and supported ~= true) or supported == false
		or (context.debug and context.debug.bypass_post) then return end
	local limits = caps.limits or {}
	local function exceeds(size, limit) return limit and limit > 0 and size > limit end
	if exceeds(math.max(width, height), limits.max_texture_size_2d)
		or exceeds(width, limits.max_framebuffer_width) or exceeds(height, limits.max_framebuffer_height) then return end
	if state.width ~= width or state.height ~= height then
		release()
		state.width, state.height = width, height
	end
	if not state.depth_target then
		if state.failure and not context.transition then frame.depth_error = state.failure return end
		state.depth_target, state.failure = create_target("drp_gtao_depth", width, height, graphics.TEXTURE_FORMAT_R32F)
		if not state.depth_target then frame.depth_error = state.failure return end
		state.opaque = render.predicate({ "drp_cluster_opaque" })
		state.moving = render.predicate({ "drp_cluster_moving" })
		state.mask = render.predicate({ "drp_cluster_mask" })
		state.model = render.predicate({ "model" })
		state.clear = {
			[graphics.BUFFER_TYPE_COLOR0_BIT] = vmath.vector4(0),
			[graphics.BUFFER_TYPE_DEPTH_BIT] = 1,
		}
	end
	render_depth(camera)
	render.set_render_target(render.RENDER_TARGET_DEFAULT)
	frame["scene.linear_depth"] = { target = state.depth_target, width = width, height = height,
		camera = camera.component, frame = context.frame }
end

function M.build(graph)
	graph:pass({ name = "depth.linear", stage = "render_before_scene",
		writes = { "scene.linear_depth" }, execute = execute })
end

M.finalize = release
return M
