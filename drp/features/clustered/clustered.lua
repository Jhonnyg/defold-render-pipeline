local local_lights = require("drp.features.clustered.lights")
local native = require("drp.internal.native")
local project_config = require("drp.internal.config")
local resources = require("drp.internal.resources")
local config = require("drp.features.clustered.config")
local requirements = require("drp.features.clustered.requirements")

local M = {}
M.name = "clustered"
M.label = "Clustered"
M.requirements = { "compute_shaders", "storage_buffers", "clustered_resources" }

local MAX_SHADER_LIGHTS = config.shader_light_capacity
local MAX_LIGHTS_PER_CLUSTER = config.list_capacity
-- Material textures and uniform blocks occupy descriptor set 1. Keep all
-- extension-owned storage buffers in set 2 so their explicit bindings cannot
-- collide with resources contributed by built-in glTF or another material include.
local STORAGE_SET = 2

local BUFFER_DESCRIPTORS = {
	{ name = "cluster_bounds", binding = 0, bytes_per_cluster = 32 },
	{ name = "cluster_depth_ranges", binding = 1, bytes_per_tile = 8 },
	{ name = "cluster_metadata", binding = 2, bytes_per_cluster = 8 },
	{ name = "cluster_light_indices", binding = 3, bytes_per_index = 4 },
	{ name = "cluster_counters", binding = 4, fixed_size = 16 },
	{ name = "cluster_overflow", binding = 5, bytes_per_cluster = 4 },
}

local state = {
	depth_range_culling = true,
	enabled = false,
	available = false,
	render_available = false,
	warned = false,
	buffers = {},
	buffer_sizes = {},
	width = 0,
	height = 0,
	grid_x = 0,
	grid_y = 0,
	grid_z = 0,
	tile_size = 0,
	max_lights_per_cluster = 0,
	index_capacity = 0,
	bounds_dirty = true,
	projection = nil,
	near_z = 0,
	far_z = 0,
	debug_description_printed = false,
	capacity_clamped = false,
	total_buffer_bytes = 0,
}

local function ceil_div(value, divisor)
	return math.floor((value + divisor - 1) / divisor)
end

local function clustered_requested(context)
	local settings = context.profile and context.profile.settings or nil
	local rendering = settings and settings.rendering or nil
	return rendering and rendering.path == "forward_plus"
end

local function warn_once(message)
	if not state.warned then
		print("DRP clustered lighting: " .. message)
		state.warned = true
	end
end

local function delete_buffers()
	if native.is_available() then
		for _, descriptor in ipairs(BUFFER_DESCRIPTORS) do
			local handle = state.buffers[descriptor.name]
			if handle then
				native.unbind_storage_buffer(handle)
				native.delete_storage_buffer(handle)
			end
		end
	end
	state.buffers = {}
	state.buffer_sizes = {}
end

local function reset_allocations()
	state.uploaded_lights, state.local_count = nil, 0
	delete_buffers()
	state.available = false
	state.debug_pass, state.debug_frame = nil, nil
	state.width = 0
	state.height = 0
	state.grid_x = 0
	state.grid_y = 0
	state.grid_z = 0
	state.tile_size = 0
	state.max_lights_per_cluster = 0
	state.index_capacity = 0
	state.bounds_dirty = true
	state.projection = nil
	state.near_z = 0
	state.far_z = 0
	state.debug_description_printed = false
	state.capacity_clamped = false
	state.total_buffer_bytes = 0
end

local function buffer_size(descriptor, cluster_count, tile_count, index_capacity)
	if descriptor.fixed_size then
		return descriptor.fixed_size
	elseif descriptor.bytes_per_cluster then
		return descriptor.bytes_per_cluster * cluster_count
	elseif descriptor.bytes_per_tile then
		return descriptor.bytes_per_tile * tile_count
	end
	return descriptor.bytes_per_index * index_capacity
end

local function configure(context, width, height)
	state.uploaded_lights, state.local_count = nil, 0
	if not state.enabled or width < 1 or height < 1 then
		state.available = false
		return
	end
	if not native.is_available() then
		state.available = false
		warn_once("the native storage-buffer bridge is unavailable")
		return
	end

	local features = context.capabilities and context.capabilities.features or {}
	if features.compute_shaders == false or features.storage_buffers == false or
		features.clustered_resources == false then
		state.available = false
		warn_once("compute shaders, storage buffers, or clustered render resources are unavailable")
		return
	end

	local missing_limits = requirements.missing_limits(context.capabilities or {})
	if #missing_limits > 0 then
		state.available = false
		warn_once(table.concat(missing_limits, "; "))
		return
	end

	local lighting = context.profile.settings.lighting or {}
	local tile_size = math.max(8, math.floor(lighting.cluster_tile_size or 96))
	local grid_z = math.max(1, math.floor(lighting.cluster_z_slices or 16))
	local requested_max_lights = math.max(1,
		math.floor(lighting.max_lights_per_cluster or config.max_lights_per_cluster))
	local max_lights = requested_max_lights
	max_lights = math.min(max_lights, MAX_LIGHTS_PER_CLUSTER)

	local grid_x = ceil_div(width, tile_size)
	local grid_y = ceil_div(height, tile_size)
	if grid_x > 65535 or grid_y > 65535 or grid_z > 65535 then
		state.available = false
		warn_once("cluster dimensions exceed the portable compute dispatch limit")
		return
	end
	local tile_count = grid_x * grid_y
	local cluster_count = grid_x * grid_y * grid_z
	local maximum_range = context.capabilities and context.capabilities.limits and
		context.capabilities.limits.max_storage_buffer_range or nil
	if maximum_range and maximum_range > 0 then
		-- Reserve the same number of entries for every cluster. Merely truncating
		-- the global list lets early workgroups consume the entire buffer and makes
		-- later screen regions lose all lighting in an order-dependent way.
		local device_entries_per_cluster = math.floor(maximum_range / 4 / cluster_count)
		if device_entries_per_cluster < 1 then
			state.available = false
			warn_once("the device storage-buffer limit cannot hold one light index per cluster")
			return
		end
		max_lights = math.min(max_lights, device_entries_per_cluster)
	end
	local index_capacity = cluster_count * max_lights

	local required_sizes = {}
	local total_buffer_bytes = 0
	for _, descriptor in ipairs(BUFFER_DESCRIPTORS) do
		local size = buffer_size(descriptor, cluster_count, tile_count, index_capacity)
		required_sizes[descriptor.name] = size
		total_buffer_bytes = total_buffer_bytes + size
		if maximum_range and maximum_range > 0 and size > maximum_range then
			state.available = false
			warn_once(descriptor.name .. " exceeds the device storage-buffer limit")
			return
		end
	end

	for _, descriptor in ipairs(BUFFER_DESCRIPTORS) do
		local name = descriptor.name
		local size = required_sizes[name]
		local handle = state.buffers[name]
		local ok, result
		if handle then
			if state.buffer_sizes[name] ~= size then
				ok, result = pcall(native.resize_storage_buffer, handle, size,
					native.BUFFER_USAGE_DYNAMIC_DRAW)
			else
				ok, result = true, true
			end
		else
			ok, result = pcall(native.create_storage_buffer, size,
				native.BUFFER_USAGE_DYNAMIC_DRAW)
			if ok then
				handle = result
				state.buffers[name] = handle
			end
		end
		if not ok or not result then
			reset_allocations()
			warn_once("failed to allocate " .. name .. ": " .. tostring(result))
			return
		end
		state.buffer_sizes[name] = size
	end

	local grid_changed = state.width ~= width or state.height ~= height or
		state.grid_x ~= grid_x or state.grid_y ~= grid_y or state.grid_z ~= grid_z or
		state.tile_size ~= tile_size
	state.width = width
	state.height = height
	state.grid_x = grid_x
	state.grid_y = grid_y
	state.grid_z = grid_z
	state.tile_size = tile_size
	state.max_lights_per_cluster = max_lights
	state.index_capacity = index_capacity
	state.capacity_clamped = max_lights < requested_max_lights
	state.total_buffer_bytes = total_buffer_bytes
	state.bounds_dirty = state.bounds_dirty or grid_changed
	state.available = true
	state.warned = false
	if not state.debug_description_printed then
		print(string.format(
			"DRP clustered lighting: %dx%dx%d clusters, %d lights/cluster, %.1f KiB buffers; set lighting.cluster_debug=true for the occupancy heatmap",
			grid_x, grid_y, grid_z, max_lights, total_buffer_bytes / 1024
		))
		if state.capacity_clamped then
			print(string.format(
				"DRP clustered lighting: profile capacity %d was clamped to the effective shader/device limit of %d",
				requested_max_lights, max_lights
			))
		end
		state.debug_description_printed = true
	end
end

-- Grow only when needed. The GPU writes compact indices after the active
-- records, so clearing or shortening the list requires no buffer resize.
local function sync_lights(context, shadows)
	local data = local_lights.data
	if shadows then data = data .. shadows.metadata end
	if state.uploaded_lights == data then return true end
	local size = state.buffer_sizes.cluster_light_indices
	local required = state.index_capacity * 4 + #data
	local limits = (context.capabilities or {}).limits or {}
	local maximum = limits.max_storage_buffer_range or 0
	if maximum <= 0 then maximum = 4294967292 end
	if required > math.min(maximum, 4294967292) then
		return nil, "local lights exceed the storage-buffer range"
	end
	local handle = state.buffers.cluster_light_indices
	if required > size then
		local bytes = math.min(maximum, 4294967292, state.index_capacity * 4 + math.ceil(#data / 4096) * 4096)
		if not native.resize_storage_buffer(handle, bytes, native.BUFFER_USAGE_DYNAMIC_DRAW) then
			return nil, "failed to grow clustered light storage"
		end
		state.total_buffer_bytes = state.total_buffer_bytes + bytes - size
		state.buffer_sizes.cluster_light_indices = bytes
	end
	if #data > 0 and not native.update_storage_buffer(handle, 0, data) then
		return nil, "failed to upload clustered lights"
	end
	state.uploaded_lights, state.local_count = data, local_lights.count
	return true
end

-- Optional packed proxy lists occupy a second word per cluster after all
-- overflow counts. Grow on demand so other renderers keep their allocation.
local function reserve_masks()
	local size = state.grid_x * state.grid_y * state.grid_z * 4
	local old = state.buffer_sizes.cluster_overflow
	if old < 2 * size then
		-- The existing bounds buffer already fits eight words per cluster.
		local ok, resized = pcall(native.resize_storage_buffer, state.buffers.cluster_overflow,
			2 * size, native.BUFFER_USAGE_DYNAMIC_DRAW)
		if not ok or not resized then return nil end
		state.buffer_sizes.cluster_overflow = 2 * size
		state.total_buffer_bytes = state.total_buffer_bytes + 2 * size - old
	end
	return size
end

local function bind_cluster_buffers()
	for _, descriptor in ipairs(BUFFER_DESCRIPTORS) do
		native.bind_storage_buffer(state.buffers[descriptor.name], STORAGE_SET, descriptor.binding)
	end
end

local function matrix_changed(a, b)
	if not a or not b then
		return true
	end
	return a.m00 ~= b.m00 or a.m01 ~= b.m01 or a.m02 ~= b.m02 or a.m03 ~= b.m03 or
		a.m10 ~= b.m10 or a.m11 ~= b.m11 or a.m12 ~= b.m12 or a.m13 ~= b.m13 or
		a.m20 ~= b.m20 or a.m21 ~= b.m21 or a.m22 ~= b.m22 or a.m23 ~= b.m23 or
		a.m30 ~= b.m30 or a.m31 ~= b.m31 or a.m32 ~= b.m32 or a.m33 ~= b.m33
end

local function update_projection(projection, near_z, far_z)
	if matrix_changed(state.projection, projection) or
		state.near_z ~= near_z or state.far_z ~= far_z then
		state.projection = vmath.matrix4(projection)
		state.near_z = near_z
		state.far_z = far_z
		state.bounds_dirty = true
	end
end

local function make_constants(context, common, view, projection, near_z, far_z, shadows, contacts)
	common.cluster_projection = projection
	common.cluster_grid = vmath.vector4(
		state.grid_x,
		state.grid_y,
		state.grid_z,
		state.max_lights_per_cluster
	)
	common.cluster_screen = vmath.vector4(
		state.width,
		state.height,
		state.tile_size,
		1.0 / state.tile_size
	)
	common.cluster_z_params = vmath.vector4(near_z, far_z, 0, 0)
	local lighting = context.profile.settings.lighting or {}
	local debug_view = context.debug and context.debug.view
	local explicit_debug_view = debug_view and debug_view ~= "none"
	-- A shared view takes precedence without changing the legacy override.
	-- Returning to the scene restores any explicitly configured heatmap.
	local debug_enabled = debug_view == "clustered.occupancy"
		or (not explicit_debug_view and lighting.cluster_debug ~= false)
	-- y points to the first metadata word (+1 so zero explicitly disables lookup).
	common.cluster_debug = vmath.vector4(debug_enabled and 1 or 0, shadows and (#local_lights.data / 4 + 1) or 0,
		debug_view == "shadows.cascades" and 1 or 0, contacts and contacts.count or 0)

	local build = render.constant_buffer()
	build.inverse_projection = vmath.inv(projection)
	build.cluster_grid = common.cluster_grid
	build.cluster_screen = common.cluster_screen
	build.cluster_z_params = common.cluster_z_params

	local assign = render.constant_buffer()
	assign.view_matrix = view
	assign.cluster_grid = common.cluster_grid
	assign.cluster_z_params = vmath.vector4(near_z, far_z, 0, shadows and #shadows.metadata / 4 or 0)
	assign.cluster_limits = vmath.vector4(
		state.max_lights_per_cluster,
		state.index_capacity,
		state.local_count,
		state.depth_range_culling and 0 or 1
	)

	return build, assign
end

local function reset_clusters(assign)
	render.set_compute("drp_cluster_reset")
	bind_cluster_buffers()
	render.dispatch_compute(ceil_div(state.grid_x, 64), state.grid_y, 1, {
		constants = assign,
	})
	render.set_compute()
end

local function build_clusters(build, assign)
	if state.bounds_dirty then
		render.set_compute("drp_cluster_build")
		bind_cluster_buffers()
		render.dispatch_compute(
			ceil_div(state.grid_x, 4),
			ceil_div(state.grid_y, 4),
			ceil_div(state.grid_z, 4),
			{ constants = build }
		)
		state.bounds_dirty = false
	end

	-- Selecting this compute program causes Defold to bind its engine-owned
	-- LightBuffer UBO by reflected block name. DRP only binds its own SSBOs.
	render.set_compute("drp_cluster_assign")
	bind_cluster_buffers()
	render.dispatch_compute(state.grid_x, state.grid_y, state.grid_z, {
		constants = assign,
	})
	render.set_compute()
end

local function reduce_depth(target, constants)
	render.set_compute("drp_cluster_reduce_depth")
	bind_cluster_buffers()
	render.enable_texture("drp_scene_depth", target, graphics.BUFFER_TYPE_COLOR0_BIT)
	render.dispatch_compute(state.grid_x, state.grid_y, 1, { constants = constants })
	render.disable_texture("drp_scene_depth")
	render.set_compute()
end

local function render_depth_ranges(constants, transparent_only, frustum, models)
	-- The linear depth buffer covers opaque and alpha-tested surfaces only.
	-- Transparent layers still expand the range using the original atomics.
	bind_cluster_buffers()
	render.set_color_mask(false, false, false, false)
	render.set_depth_func(graphics.COMPARE_FUNC_LEQUAL)
	render.set_depth_mask(false)

	-- Match color-pass sidedness through the glTF material, including back faces.
	render.disable_state(graphics.STATE_CULL_FACE)
	if not transparent_only then
		render.enable_material("drp_cluster_depth_opaque")
		local opaque = { frustum = frustum, constants = constants, sort_order = render.SORT_FRONT_TO_BACK }
		render.draw(state.opaque, opaque)
		render.draw(state.moving, opaque)
		if models then
			render.draw(state.model, opaque)
			render.enable_material("drp_cluster_depth_skinned")
			render.draw(state.skinned, opaque)
		end
		render.disable_material()

		render.enable_material("drp_cluster_depth_mask")
		render.draw(state.mask, {
			frustum = frustum,
			constants = constants,
			sort_order = render.SORT_FRONT_TO_BACK,
		})
		render.disable_material()
	end

	render.enable_material("drp_cluster_depth_transparent")
	render.draw(state.transparent, {
		frustum = frustum,
		constants = constants,
		sort_order = render.SORT_BACK_TO_FRONT,
	})
	render.disable_material()
	render.set_color_mask(true, true, true, true)
end

function M.initialize(context)
	-- Custom renderers must register drp_cluster_reduce_depth before opting in.
	state.depth_mode = project_config.string("drp.cluster_depth_mode", "auto")
	state.enabled = clustered_requested(context)
	state.render_available = _G.render ~= nil and _G.graphics ~= nil and _G.vmath ~= nil

	for _, descriptor in ipairs(BUFFER_DESCRIPTORS) do
		-- TODO(engine-reflection): Storage buffers currently pass through parts of
		-- the render-uniform warning path even though the native bridge binds them
		-- correctly. Remove this workaround boundary once SSBO reflection/binding
		-- is fully public and consistently classified by the render API.
		local ok, err = resources.declare("clustered." .. descriptor.name, {
			type = "storage_buffer",
			owner = "clustered",
			set = STORAGE_SET,
			binding = descriptor.binding,
		})
		assert(ok, err)
	end

	-- Profile and resource tests run the pipeline outside a Defold render-script
	-- context. The feature contract still registers there, while GPU setup waits
	-- until the actual render runtime is present.
	if not state.render_available then
		return
	end

	state.opaque = render.predicate({ "drp_cluster_opaque" })
	state.model = render.predicate({ "model" })
	state.skinned = render.predicate({ "drp_gi_receiver_skinned" })
	state.moving = render.predicate({ "drp_cluster_moving" })
	state.mask = render.predicate({ "drp_cluster_mask" })
	state.transparent = render.predicate({ "drp_cluster_transparent" })
end

function M.on_profile_changed(context)
	local enabled = clustered_requested(context)
	local was_enabled = state.enabled
	state.enabled = enabled
	if not enabled or not state.render_available then
		if was_enabled then
			reset_allocations()
		end
		return
	end
	local viewport = context.viewport
	if viewport then
		configure(context, viewport.width, viewport.height)
	end
end

function M.resize(context, width, height)
	if state.enabled and state.render_available then
		configure(context, width, height)
	end
end

function M.begin_frame()
	state.debug_pass, state.debug_frame = nil, nil
	state.depth_source = "inactive"
end

function M.prepare_scene(context, pass, frame)
	if not state.render_available or not state.enabled or not state.available then
		return
	end
	local camera = context.camera
	if not camera then
		return
	end

	-- Logarithmic slices require finite positive view depths. Leave the scene's
	-- forward path selected when an orthographic clip range crosses the eye.
	local camera_near, camera_far = camera.near, camera.far
	if type(camera_near) ~= "number" or type(camera_far) ~= "number"
		or not (camera_near > 0 and camera_far > camera_near and camera_far < math.huge) then
		return
	end

	if pass.request_cluster_masks and state.grid_x * state.grid_y <= 65535 * 64 then
		pass.cluster_mask_bytes = reserve_masks()
	end
	local shadows = frame and frame["shadow.maps"]
	local ok, uploaded, reason = pcall(sync_lights, context, shadows)
	if shadows and (not ok or not uploaded) then
		-- A small device may fit the lights but not their optional map records.
		shadows.reason = tostring(reason or uploaded)
		shadows, state.uploaded_lights = nil, nil
		ok, uploaded, reason = pcall(sync_lights, context)
	end
	if not ok or not uploaded then
		-- Never read stale records. Keep ordinary engine lighting usable.
		state.uploaded_lights, state.local_count = nil, 0
		warn_once(tostring(reason or uploaded))
	end
	local near_z = math.max(camera_near, 0.0001)
	local far_z = math.max(camera_far, near_z + 0.0001)
	local projection = pass.projection or camera.projection
	update_projection(projection, near_z, far_z)
	-- Supplementary lights live in the cluster buffers. Keep their receivers
	-- on the same lighting path when shadow maps are disabled or unavailable.
	pass.clustered_models = state.local_count > 0 or shadows ~= nil
	local shadow_lights = shadows ~= nil or (state.local_count > 0 and #local_lights.shadows > 0)
	local full_grid = state.depth_mode == "off" or (state.depth_mode == "auto" and shadow_lights)
	state.depth_range_culling = not pass.skip_cluster_depth and not full_grid
	local depth = pass.linear_depth
	-- Unjittered prepass tiles do not cover the same samples as a jittered scene.
	local use_depth = not pass.projection and state.depth_range_culling and state.depth_mode == "compute"
		and depth and depth.target and depth.frame == context.frame and depth.camera == camera.component
		and depth.width == state.width and depth.height == state.height
	local contacts = shadows and frame["shadow.contacts"]
	local build, assign = make_constants(context, pass.constants,
		camera.view, projection, near_z, far_z, shadows, contacts)
	if contacts then
		-- The visibility pass preserves AO in red. Reuse its sampler so the
		-- combined path fits the same devices as shadow maps alone.
		local binding = pass.ao_binding
		if not binding then
			binding = { sampler = "drp_ao_texture", attachment = graphics.BUFFER_TYPE_COLOR0_BIT }
			pass.textures[#pass.textures + 1] = binding
		end
		binding.target = contacts.target
		pass.constants.drp_ao_projection = camera.projection
	end

	-- Both producers overwrite all tiles and reset the allocation counters.
	-- Missing or stale GTAO depth must never suppress lighting for this frame.
	if use_depth then
		reduce_depth(depth.target, build)
		state.depth_source = "compute"
	else
		reset_clusters(assign)
		state.depth_source = state.depth_range_culling and "raster" or "off"
	end
	if state.depth_range_culling then
		render_depth_ranges(pass.constants, use_depth, pass.frustum, pass.clustered_models)
	end
	build_clusters(build, assign)

	pass.lighting_path = "clustered"
	if shadows then
		pass.shadows = true
		pass.prime_depth = shadows.prime_depth
		shadows.pass = pass
		for _, binding in ipairs(shadows.textures) do
			pass.textures[#pass.textures + 1] = binding
		end
	end
	if pass.constants.cluster_debug.x == 1 then
		state.debug_pass = pass
		state.debug_frame = context.frame
	end
	for _, descriptor in ipairs(BUFFER_DESCRIPTORS) do
		pass.storage_buffers[#pass.storage_buffers + 1] = {
			handle = state.buffers[descriptor.name],
			set = STORAGE_SET,
			binding = descriptor.binding,
		}
	end
end

function M.get_properties()
	return {
		{
			id = "enabled", type = "boolean",
			ui = { label = "Clustered lighting" },
			diagnostic_key = "enabled",
			path = "rendering.path", default = false,
			on_value = "forward_plus", off_value = "forward",
		},
		{
			id = "tile_size", type = "number",
			ui = { label = "Tile size (pixels)", min = 32, max = 256, step = 8 },
			diagnostic_key = "tile_size",
			path = "lighting.cluster_tile_size", default = 96,
			limits = { min = 8 },
			integer = true,
		},
		{
			id = "z_slices", type = "number",
			ui = { label = "Depth slices", min = 1, max = 64, step = 1 },
			diagnostic_key = "grid_z",
			path = "lighting.cluster_z_slices", default = 16,
			limits = { min = 1 },
			integer = true,
		},
		{
			id = "max_lights_per_cluster", type = "number",
			ui = { label = "Lights per cluster", min = 1, max = MAX_LIGHTS_PER_CLUSTER, step = 1 },
			diagnostic_key = "max_lights_per_cluster",
			path = "lighting.max_lights_per_cluster", default = config.max_lights_per_cluster,
			limits = { min = 1, max = MAX_LIGHTS_PER_CLUSTER },
			integer = true,
		},
	}
end

function M.get_debug_views()
	return {
		{
			id = "clustered.occupancy",
			label = "Cluster occupancy",
			description = "Lights per cluster and overflow, shown on scene geometry.",
			kind = "scene",
		},
	}
end

function M.get_debug_source(context, id)
	if id ~= "clustered.occupancy" then
		return nil, "unknown clustered debug view"
	end
	if not state.enabled then
		return nil, "clustered lighting is disabled"
	end
	if not state.render_available then
		return nil, "render runtime unavailable"
	end
	if not state.available then
		return nil, "clustered lighting resources unavailable"
	end

	-- Preparing buffers does not guarantee a scene was drawn. Availability is
	-- tied to completion of the exact pass that selected the heatmap this frame.
	local pass = state.debug_pass
	if state.debug_frame ~= context.frame or not pass or not pass.rendered
		or pass.lighting_path ~= "clustered" then
		return nil, "cluster occupancy view was not rendered this frame"
	end
	return {
		kind = "scene",
		width = state.width,
		height = state.height,
	}
end

function M.get_diagnostics()
	local reason
	if not state.enabled then
		reason = "Forward lighting active (up to 8 lights). Scene lights remain enabled."
	elseif not state.render_available then
		reason = "Render runtime unavailable."
	elseif not state.available then
		reason = "Clustered resources unavailable; using forward lighting."
	end
	local cluster_count = state.grid_x * state.grid_y * state.grid_z
	return {
		enabled = state.enabled,
		available = state.available,
		reason = reason,
		grid_x = state.grid_x,
		grid_y = state.grid_y,
		grid_z = state.grid_z,
		cluster_count = cluster_count,
		tile_size = state.tile_size,
		shader_light_capacity = MAX_SHADER_LIGHTS,
		max_lights_per_cluster = state.max_lights_per_cluster,
		index_capacity = state.index_capacity,
		capacity_clamped = state.capacity_clamped,
		storage_bytes = state.total_buffer_bytes,
		maximum_light_tests = cluster_count * (MAX_SHADER_LIGHTS + (state.local_count or 0)),
		local_light_count = state.local_count or 0,
		local_light_bytes = (state.local_count or 0) * local_lights.stride,
		depth_range_culling = state.depth_range_culling,
		depth_source = state.depth_source,
		buffer_sizes = {
			cluster_bounds = state.buffer_sizes.cluster_bounds or 0,
			cluster_depth_ranges = state.buffer_sizes.cluster_depth_ranges or 0,
			cluster_metadata = state.buffer_sizes.cluster_metadata or 0,
			cluster_light_indices = state.buffer_sizes.cluster_light_indices or 0,
			cluster_counters = state.buffer_sizes.cluster_counters or 0,
			cluster_overflow = state.buffer_sizes.cluster_overflow or 0,
		},
	}
end

function M.finalize()
	reset_allocations()
end

function M.build(graph)
	graph:hook("begin_frame")
	graph:hook("prepare_scene", {
		observes = { "scene.linear_depth" }, optional = { "gi.proxies", "scene.projection", "shadow.maps", "shadow.contacts" },
		writes = { "scene.lighting" },
	})
end

return M
