local M = {}

local function check_glossy_bounds()
	local visible = require("drp.features.gi.hybrid").visible
	local vector = vmath.vector4
	local ops = {
		__add = function(a,b) return vector(a.x+b.x,a.y+b.y,a.z+b.z,a.w+b.w) end,
		__sub = function(a,b) return vector(a.x-b.x,a.y-b.y,a.z-b.z,a.w-b.w) end,
	}
	vmath.vector4 = function(...) return setmetatable(vector(...), ops) end
	local view = {
		m00=1, m01=0, m02=0, m03=-2, m10=0, m11=1, m12=0, m13=0,
		m20=0, m21=0, m22=1, m23=0, m30=0, m31=0, m32=0, m33=1,
	}
	local camera = { projection = setmetatable({}, { __mul = function(_,m) return m end }), view = view }
	local behind = {1,0,2, 2,1,3}
	assert(visible(camera, nil) and not visible(camera, {}))
	assert(not visible(camera, {behind, {-2,0,0, 0,1,0}, {2,2,0, 3,3,1}}))
	assert(visible(camera, {behind, {0,0,0, 1,1,0}}))
	assert(visible(camera, {{2,-2,-2, 4,2,2}}))
	vmath.vector4 = vector
end

function M.run()
	local saved = {}
	for _, name in ipairs({ "sys", "graphics", "vmath", "render", "camera", "drp_native", "hash" }) do
		saved[name] = rawget(_G, name)
	end
	local width, height = 960, 640
	local camera_near = 0.1
	local build_resources = "1"
	local gi_path, launch_view, draw_gui, volume_path, volume_models, renderer, prebind
	local half_rough, rough_resolution, probe_updates, layers, feather, gi_updates, gi_profile, probe_half
	local projection = { m00 = 1, m11 = 1, m22 = 1, m33 = 1 }
	local calls, buffers, next_id = {}, {}, 0
	local selected_compute, depth_mode, bound_depth
	local limits = {
		max_storage_buffers_per_stage = 8,
		max_compute_workgroup_size_x = 256,
		max_compute_workgroup_size_y = 256,
		max_compute_workgroup_size_z = 64,
		max_compute_workgroup_invocations = 256,
		max_compute_shared_memory_size = 32768,
		max_uniform_buffer_range = 65536,
		max_storage_buffer_range = 134217728,
	}
	_G.sys = {
		get_config = function(name, default)
			if name == "drp.cluster_depth_mode" then return depth_mode or default end
			if name == "drp.debug_view" then return launch_view or default end
			if name == "drp.gi_reflection_sky_red" then return "0.5" end
			if name == "drp.gi_reflection_sky_gain" then return "2" end
			if name == "drp.draw_gui" then return draw_gui or default end
			if name == "bootstrap.render" then return renderer or default end
			if name == "drp.gi_prebind" then return prebind or default end
			if name == "drp.gi_path" then return gi_path or default end
			if name == "drp.gi_probe_half" then return probe_half or default end
			if name == "drp.gi_profile" then return gi_profile or default end
			if name == "drp.gi_ssr_layers" then return layers or default end
			if name == "drp.gi_ssr_feather" then return feather or default end
			if name == "drp.gi_updates" then return gi_updates or default end
			if name == "drp.gi_probe_updates" then return probe_updates or default end
			if name == "drp.gi_half_rough" then return half_rough or default end
			if name == "drp.gi_rough_resolution" then return rough_resolution or default end
			if name == "drp.gi_volume_path" then return volume_path or default end
			if name == "drp.gi_volume_models" then return volume_models or default end
			return name == "drp.clustered_resources" and build_resources or default
		end,
		get_config_number = function(key, default) return key == "render.clear_color_blue" and 0.7 or default end,
		get_sys_info = function() return { system_name = "Windows" } end,
	}
	_G.graphics = setmetatable({}, { __index = function(_, key) return key end })
	_G.vmath = {
		dot = function(a,b) return a.x*b.x + a.y*b.y + a.z*b.z + a.w*b.w end,
		matrix4_orthographic = function() return projection end,
		vector4 = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end,
		matrix4 = function(value)
			local copy = {}; for key, item in pairs(value or {}) do copy[key] = item end; return copy
		end,
		inv = function(value) return { c3 = { x = 4, y = 2, z = -3 } } end,
	}
	_G.render = setmetatable({
		predicate = function(tags) return tags[1] end,
		constant_buffer = function() return {} end,
		get_window_width = function() return width end,
		get_window_height = function() return height end,
		set_compute = function(name) selected_compute = name end,
		dispatch_compute = function(x, y, z, options)
			assert(x <= 65535 and y <= 65535 and z <= 65535, "dispatch exceeds device limit")
			calls[#calls + 1] = { name = selected_compute, x = x, y = y, z = z,
				depth = bound_depth, screen = options.constants.cluster_screen, limits = options.constants.cluster_limits,
				update = options.constants.gi_update, build = options.constants.gi_build,
				volume = options.constants.gi_volume_options,
				filter_params = options.constants.gi_filter_params,
				denoise = options.constants.gi_denoise,
				transfer = selected_compute == "drp_gi_sources" and options.constants.gi_transfer or nil,
				eye = options.constants.gi_eye,
				iteration = options.constants.gi_iteration,
				sky = options.constants.gi_probe_sky,
				range = options.constants.gi_probe_range,
				proxy_grid = options.constants.gi_proxy_grid,
				actors = selected_compute == "drp_gi_actors" and options.constants or nil,
				gains = options.constants.gi_gains }
		end,
	}, { __index = function() return function() end end })
	_G.camera = {
		get_cameras = function() return { 1 } end,
		get_enabled = function() return true end,
		get_view = function() return projection end,
		get_projection = function() return projection end,
		get_near_z = function() return camera_near end,
		get_far_z = function() return 100 end,
	}
	_G.drp_native = {
		get_capabilities = function()
			return { features = { compute_shaders = true, storage_buffers = true }, limits = limits }
		end,
		create_storage_buffer = function(size)
			next_id = next_id + 1; buffers[next_id] = size; return next_id
		end,
		resize_storage_buffer = function(id, size) assert(buffers[id]); buffers[id] = size; return true end,
		bind_storage_buffer = function(id) assert(buffers[id], "deleted buffer rebound"); return true end,
		unbind_storage_buffer = function(id) assert(buffers[id]); return true end,
		delete_storage_buffer = function(id) assert(buffers[id]); buffers[id] = nil; return true end,
		reset = function() assert(next(buffers) == nil, "feature leaked buffers"); return true end,
	}

	local pipeline = require("drp.internal.pipeline")
	local function frame()
		calls = {}
		local _, err = pipeline.begin_frame(1 / 60, width, height)
		assert(not err, err)
		assert(pipeline.render())
		if build_resources == "0" then
			assert(not pipeline.get_feature_diagnostics("clustered"))
			assert(not pipeline.get_feature_diagnostics("gi"))
			return
		end
		return assert(pipeline.get_feature_diagnostics("clustered"))
	end
	local function count_buffers()
		local count = 0; for _ in pairs(buffers) do count = count + 1 end; return count
	end

	pipeline.finalize()
	assert(pipeline.initialize({ quality = "ultra", strict_capabilities = true }))
	width, height = 3840, 2160
	local diagnostics = frame()
	assert(diagnostics.depth_source == "raster" and calls[1].name == "drp_cluster_reset")
	assert(diagnostics.cluster_count == 115200)
	local assignment = calls[#calls]
	assert(assignment.name == "drp_cluster_assign")
	assert(assignment.x * assignment.y * assignment.z == diagnostics.cluster_count)
	assert(assignment.x == 80 and assignment.y == 45 and assignment.z == 32)
	frame()
	assert(#calls == 2, "stable projection should reuse cluster bounds")
	projection.m00 = 2
	frame()
	assert(#calls == 3, "projection changes must rebuild bounds")

	-- Clip ranges crossing the eye cannot use logarithmic depth slicing.
	camera_near = -1
	frame()
	assert(#calls == 0, "non-positive near planes must use conventional shading")
	camera_near = 0.1

	-- Change profile and viewport repeatedly, checking actual allocation lifetime.
	for index = 1, 60 do
		local profile = ({ "medium", "high", "ultra", "low" })[(index - 1) % 4 + 1]
		assert(pipeline.set_quality(profile))
		width, height = 640 + index * 8, 480 + index * 4
		frame()
		assert(count_buffers() == (profile == "low" and 0 or 6))
	end
	pipeline.finalize()

	local minima = {
		max_storage_buffers_per_stage = 6,
		max_compute_workgroup_size_x = 64,
		max_compute_workgroup_size_y = 4,
		max_compute_workgroup_size_z = 4,
		max_compute_workgroup_invocations = 64,
		max_compute_shared_memory_size = 2320,
		max_uniform_buffer_range = 4112,
	}
	for name, minimum in pairs(minima) do
		local original = limits[name]
		for _, strict in ipairs({ false, true }) do
			limits[name] = minimum - 1
			assert(pipeline.initialize({ quality = "high", strict_capabilities = strict }))
			assert(pipeline.get_effective_quality() == "low", name .. " must reject clustering")
			frame()
			assert(#calls == 0 and count_buffers() == 0)
			pipeline.finalize()
		end
		limits[name] = minimum
		assert(pipeline.initialize({ quality = "high", strict_capabilities = true }))
		assert(pipeline.get_effective_quality() == "high", name .. " must accept its exact minimum")
		pipeline.finalize()
		limits[name] = original
	end

	local bindings = limits.max_storage_buffers_per_stage
	limits.max_storage_buffers_per_stage = nil
	assert(pipeline.initialize({ quality = "medium", strict_capabilities = true }))
	assert(pipeline.get_effective_quality() == "low")
	pipeline.finalize()
	limits.max_storage_buffers_per_stage = bindings

	-- A supported pipeline must also fall back on a runtime capability change.
	assert(pipeline.initialize({ quality = "medium" }))
	width, height = 960, 640
	frame()
	assert(pipeline.set_capabilities({ limits = { max_storage_buffers_per_stage = 4 } }))
	frame()
	assert(pipeline.get_effective_quality() == "low" and count_buffers() == 0 and #calls == 0)
	assert(pipeline.set_capabilities({ limits = { max_storage_buffer_range = 35840 } }))
	diagnostics = frame()
	assert(diagnostics.max_lights_per_cluster == 8 and diagnostics.capacity_clamped)
	assert(diagnostics.buffer_sizes.cluster_bounds == 35840)
	assert(diagnostics.buffer_sizes.cluster_light_indices == 35840)
	pipeline.finalize()

	-- A compatibility export is a permanent resource constraint, even if an
	-- application tries to override capabilities or select a clustered profile.
	build_resources = "0"
	assert(pipeline.initialize({ quality = "ultra", capabilities = { features = { clustered_resources = true } } }))
	assert(pipeline.get_effective_quality() == "low")
	frame()
	assert(#calls == 0 and count_buffers() == 0)
	assert(pipeline.set_quality("medium"))
	frame()
	assert(pipeline.get_effective_quality() == "low" and #calls == 0)
	local rejected, rejection = pipeline.set_runtime_overrides({ rendering = { path = "forward_plus" } })
	assert(not rejected and rejection, "runtime overrides must be validated before activation")
	assert(pipeline.set_quality("low"), "a rejected override must not poison later requests")
	frame()
	assert(#calls == 0)
	pipeline.finalize()

	-- Integrate the scene feature and HDR resolve through the real dispatcher.
	build_resources = "1"
	_G.hash = function(value) return value end
	local target_alive, scene_draws, resolves = false, {}, 0
	drp_native.submit_fullscreen = function(path)
		assert(path == "/drp/features/hdr/tonemap.materialc")
		return true
	end
	render.render_target = function() assert(not target_alive); target_alive = true; return "hdr-target" end
	render.delete_render_target = function() assert(target_alive); target_alive = false end
	render.draw = function(predicate, options)
		if predicate == "drp_hdr_tonemap" then
			assert(target_alive and #scene_draws > 0)
			for _, draw in ipairs(scene_draws) do assert(draw.linear == 1) end
			resolves = resolves + 1
		elseif predicate == "model" or predicate:match("^drp_cluster_") then
			scene_draws[#scene_draws + 1] = { predicate = predicate, linear = options.constants.drp_output_settings.x }
		end
	end
	assert(pipeline.initialize({ quality = "medium", capabilities = { features = { float_render_targets = true } } }))
	assert(pipeline.set_runtime_overrides({ post = { gtao = false } }))
	frame()
	assert(target_alive and resolves == 1)
	assert(pipeline.get_feature_diagnostics("hdr").available)
	assert(pipeline.set_runtime_overrides({ rendering = { hdr = false }, post = { gtao = false } }))
	scene_draws = {}; frame()
	assert(not target_alive and resolves == 1)
	for _, draw in ipairs(scene_draws) do assert(draw.linear == 0) end
	assert(pipeline.set_runtime_overrides({ rendering = { hdr = true }, post = { gtao = false } }))
	assert(pipeline.set_quality("low"))
	scene_draws = {}; frame()
	assert(target_alive and resolves == 2, "HDR must also work with forward material overrides")
	pipeline.finalize()
	assert(not target_alive)

	-- Reuse GTAO depth across a grid with partial tiles on both axes.
	do
		local original_width, original_height = width, height
		local ranges
		width, height = 1375, 778
		drp_native.submit_fullscreen = function() return true end
		render.render_target = function(name) return name end
		render.delete_render_target = function() end
		render.enable_texture = function(name, target, attachment)
			if name == "drp_scene_depth" then
				assert(attachment == graphics.BUFFER_TYPE_COLOR0_BIT)
				bound_depth = target
			end
		end
		render.disable_texture = function(name)
			if name == "drp_scene_depth" then bound_depth = nil end
		end
		render.enable_material = function(name)
			local kind = name:match("^drp_cluster_depth_(.+)$")
			if kind then ranges[#ranges + 1] = kind end
		end
		render.draw = function() end
		local function check(source, draws)
			ranges = {}
			local result = frame()
			assert(result.depth_source == source and result.depth_range_culling == (source ~= "off"))
			local first, last = calls[1], calls[#calls]
			if source == "compute" then
				assert(first.name == "drp_cluster_reduce_depth" and first.depth == "drp_gtao_depth")
				assert(first.x == 22 and first.y == 13 and first.z == 1)
				assert(first.screen.x == width and first.screen.y == height and first.screen.z == 64)
			else
				assert(first.name == "drp_cluster_reset")
			end
			assert(last.name == "drp_cluster_assign" and not last.depth)
			assert(table.concat(ranges, ",") == draws)
		end
		depth_mode = "compute"
		assert(pipeline.initialize({ quality = "high" }))
		check("compute", "transparent")
		assert(pipeline.set_runtime_overrides({ post = { gtao = false } }))
		check("raster", "opaque,mask,transparent")
		assert(pipeline.set_runtime_overrides({ post = { gtao = true } }))
		check("compute", "transparent")
		pipeline.finalize()
		depth_mode = "off"
		assert(pipeline.initialize({ quality = "high" }))
		check("off", "")
		pipeline.finalize()
		depth_mode = nil
		render.enable_texture, render.disable_texture = nil, nil
		width, height = original_width, original_height
	end

	-- Scene records share binding 3 with compact indices. Verify prefix growth,
	-- upload reuse, profile reallocation and clear without another SSBO.
	do
		local api = require("drp.drp")
		local previous = _G.buffer
		local uploads, packed = 0, nil
		_G.buffer = {
			VALUE_TYPE_FLOAT32 = 1,
			create = function(n, layout)
				assert(layout[1].count == 4 and layout[1].type == 1)
				return { size = n * 16 }
			end,
			get_stream = function(b) return b end,
			get_bytes = function(b)
				packed = b
				assert(#b * 4 == b.size)
				return string.rep("x", b.size)
			end,
		}
		drp_native.submit_fullscreen = nil
		drp_native.update_storage_buffer = function(id, offset, data)
			assert(offset == 0 and buffers[id] >= #data)
			uploads = uploads + 1
			return true
		end
		local scene = {}
		local point = { position = vmath.vector4(2, 3, 4), range = 10, color = vmath.vector4(1, .5, 0), intensity = 2 }
		for i = 1, 2047 do scene[i] = point end
		scene[2048] = { position = point.position, color = point.color, range = 9,
			direction = vmath.vector4(0, -2, 0), inner_angle = .3, outer_angle = .7 }
		assert(api.set_clustered_lights(scene))
		assert(packed[4] == 10 and packed[9] == 2 and packed[10] == 1)
		assert(packed[#packed-6] == -1 and packed[#packed-4] == .35)
		assert(not api.set_clustered_lights({{position = point.position, color = point.color, range = -1}}))
		assert(pipeline.initialize({ quality = "high" }))
		local info = frame()
		assert(info.local_light_count == 2048 and info.local_light_bytes == 2048 * 48)
		assert(info.buffer_sizes.cluster_light_indices >= info.index_capacity * 4 + info.local_light_bytes)
		assert(info.maximum_light_tests == info.cluster_count * (2048 + 64))
		assert(calls[#calls].limits.z == 2048 and count_buffers() == 6)
		frame()
		assert(uploads == 1)
		assert(pipeline.set_runtime_overrides({ lighting = { max_lights_per_cluster = 256 } }))
		assert(frame().max_lights_per_cluster == 256 and uploads == 2)
		assert(api.set_clustered_lights({}))
		assert(frame().local_light_count == 0 and calls[#calls].limits.z == 0)
		assert(uploads == 2)
		pipeline.finalize()
		_G.buffer = previous
		drp_native.update_storage_buffer = nil
	end

	-- Drive static GI through the real renderer and clustered dispatch.
	-- The loader has its own binary fixtures in gi_package_spec.lua.
	local reader = require("drp.features.gi.package")
	local load = reader.load
	local targets, materials, fail_spot = {}, {}, false
	local gi_settings, gi_motion, proxy_culling, shadow_scale, lookup, gloss, probe_sky, probe_depth, atlas_params
	local hints, binding_tag = true, 0
	local ui_draws = {}
	local reflection_draws, fail_hit = {}, false
	local half_draws, fail_blur, fail_half_hits = {}, false, false
	local active_target, capture_clear
	local bound = {}
	render.enable_texture = function(name, target) bound[name] = target end
	render.disable_texture = function(name) bound[name] = nil end
	render.set_render_target = function(target) active_target = target end
	render.clear = function(values)
		if active_target == "drp_gi_layers" then capture_clear = values end
	end
	local test_graph
	reader.load = function(path, limits, probes, defer, select_probes, cache)
		assert(path == "/gallery.giz")
		local data = { directions = true, probes = 4, buffers = {}, n = 40000, receivers = 38399, groups = 129, rows = 32, bake_tag = 0xfe800021, binding_tag = binding_tag, edge_hints = hints, shadow_scale = 1/256, bytes = 64 }
		if cache then data.snapshot_bytes = 4100 end
		test_graph = data
		for i = 6, 9 do data.buffers[i] = drp_native.create_storage_buffer(16) end
		return data
	end
	render.render_target = function(name, attachments)
		assert(not targets[name])
		if name == "drp_gi_half_blur" and fail_blur then return nil end
		if name == "drp_gi_half_hits" and fail_half_hits then return nil end
		if name == "drp_gi_layers" then
			local only = not attachments[graphics.BUFFER_TYPE_COLOR3_BIT]
			assert(attachments[graphics.BUFFER_TYPE_DEPTH_BIT].flags)
			assert(attachments[graphics.BUFFER_TYPE_COLOR0_BIT].format == graphics.TEXTURE_FORMAT_RGBA)
			if only then
				assert(gi_profile == "standard")
			else
				assert(attachments[graphics.BUFFER_TYPE_COLOR1_BIT].format == graphics.TEXTURE_FORMAT_RGBA)
			end
			local normal = attachments[only and graphics.BUFFER_TYPE_COLOR2_BIT or graphics.BUFFER_TYPE_COLOR3_BIT]
			assert(normal.format == graphics.TEXTURE_FORMAT_RGBA)
			-- The packed RGB response needs all fourteen payload bits in each half.
			local probe = attachments[only and graphics.BUFFER_TYPE_COLOR1_BIT or graphics.BUFFER_TYPE_COLOR2_BIT]
			assert(probe.format == graphics.TEXTURE_FORMAT_RGBA16F)
			assert(probe.min_filter == graphics.TEXTURE_FILTER_NEAREST and probe.mag_filter == graphics.TEXTURE_FILTER_NEAREST)
		elseif name == "drp_probe_atlas" then
			local color = attachments[graphics.BUFFER_TYPE_COLOR0_BIT]
			assert(color.format == graphics.TEXTURE_FORMAT_RGBA16F)
			assert(color.min_filter == graphics.TEXTURE_FILTER_LINEAR and color.mag_filter == graphics.TEXTURE_FILTER_LINEAR)
			if not test_graph.polished_side then assert(color.width == 108 and color.height == 4*7*18) end
		elseif not name:match("^drp_gi_half_") then
			assert(attachments[graphics.BUFFER_TYPE_DEPTH_BIT])
		end
		if fail_hit and name == "drp_gi_hits" then return nil end
		if fail_spot and name == "drp_gi_spot" then return nil end
		targets[name] = attachments[graphics.BUFFER_TYPE_COLOR0_BIT].width
		return name
	end
	render.delete_render_target = function(name) assert(targets[name]); targets[name] = nil end
	render.set_projection = function(p)
		if p.m00 == 1/256 then shadow_scale = p.m00 end
	end
	local shadow_draws, material = {}, nil
	local layer_order
	render.enable_material = function(name)
		materials[name] = true
		material = name
	end
	render.draw = function(predicate, options)
		if options and options.constants and options.constants.gi_shadow_mode then
			shadow_draws[#shadow_draws + 1] = { predicate, material, options.constants }
			return
		end
		if layer_order then
			if active_target == "drp_gi_layers" then
				assert(not bound.gi_source and not bound.gi_radiance)
				layer_order[#layer_order + 1] = predicate
			elseif predicate == "drp_gi_hybrid_background" then
				assert(active_target == "drp_gi_half_blur" and bound.gi_z == "drp_gi_layers")
				assert(bound.gi_radiance == "drp_gi_layers" and not bound.gi_background)
				layer_order[#layer_order + 1] = "snapshot"
			elseif predicate == "drp_gi_hybrid_trace" then
				assert(active_target == "drp_gi_half_hits")
				assert(bound.gi_background == "drp_gi_half_blur" and options.constants.gi_trace_scale.y == 1)
			elseif predicate == "drp_gi_hybrid_blur" then
				assert(active_target == "drp_gi_half_blur" and not bound.gi_background)
				assert(options.constants.gi_trace_scale.z == 1)
			end
		end
		if predicate == "drp_gi_rough" or predicate == "drp_gi_rough_resolve" then
			assert(options.constants.gi_camera_world and options.constants.gi_depth_options)
			assert(options.constants.gi_depth_options.x == (test_graph.selection_offset or 3))
			local grid = options.constants.gi_rough_grid
			assert(grid.x == math.ceil(width/2) and grid.y == math.ceil(height/2))
			assert(grid.z == (rough_resolution and 1 or 0))
			assert(grid.w == (rough_resolution == "adaptive" and 0.8 or (rough_resolution == "quarter" and 0 or 2)))
			if predicate == "drp_gi_rough" then
				assert(active_target == "drp_gi_half_hits" and not bound.gi_hits and not bound.gi_rough)
			else
				assert(bound.gi_source == "drp_gi_layers" and bound.gi_z == "drp_gi_layers")
				assert(bound.gi_hits == (targets.drp_gi_half_blur and "drp_gi_half_blur" or "drp_gi_half_hits"))
				assert(bound.gi_rough == "drp_gi_half_hits")
			end
			half_draws[#half_draws + 1] = predicate
			return
		end
		if predicate:match("^drp_gi_hybrid_") then
			half_draws[#half_draws + 1] = predicate
			return
		end
		if predicate == "gui" or predicate == "drp_debug_overlay" then ui_draws[#ui_draws + 1] = predicate end
		if options and options.constants then
			if predicate == "drp_gi_probe_atlas" then atlas_params = assert(options.constants.gi_atlas_params) end
			if predicate == "drp_cluster_opaque" and material == "drp_gi_atlas_opaque" then
				assert(options.constants.gi_depth_options.x == (test_graph.selection_offset or 3))
			end
			if predicate == "drp_cluster_opaque" and options.constants.gi_screen then
				reflection_draws[#reflection_draws + 1] = options.constants.gi_screen.x
			end
			lookup = options.constants.gi_lookup
			gloss = options.constants.gi_gloss
			probe_sky = options.constants.gi_probe_sky
			probe_depth = options.constants.gi_depth_options
			if options.constants.cluster_z_params then proxy_culling = options.constants.cluster_z_params.z end
			gi_settings, gi_motion = options.constants.gi_settings, options.constants.gi_motion
		end
	end
	drp_native.submit_fullscreen = nil
	local function start()
		assert(pipeline.initialize({ quality = "medium" }))
	end
	start()
	assert(not pipeline.get_feature_diagnostics("gi"))
	assert(frame().depth_range_culling and not next(targets))
	pipeline.finalize()

	-- A stale GI path in the clustered-only renderer must leave normal lighting usable.
	gi_path, renderer = "/gallery.giz", "/drp/clustered.renderc"
	start()
	assert(pipeline.get_feature_diagnostics("gi").reason:find("surface_gi.renderc", 1, true))
	assert(frame().depth_range_culling and not next(targets))
	pipeline.finalize()
	assert(count_buffers() == 0)
	renderer = nil
	fail_spot = true
	start()
	assert(pipeline.get_feature_diagnostics("gi").reason:find("spot"))
	assert(not next(targets) and count_buffers() == 0)
	assert(frame().depth_range_culling)
	pipeline.finalize()

	fail_spot = false
	start()
	assert(targets.drp_gi_sun == 2048 and targets.drp_gi_spot == 1024)
	assert(pipeline.set_runtime_overrides({ lighting = { gi_filter = true } }))
	pipeline.on_message("gi_lighting", { base = 0, a = 2, b = 0.25 })
	local cluster = frame()
	assert(not cluster.depth_range_culling and shadow_scale)
	assert(materials.drp_gi_diffuse_model and materials.drp_gi_diffuse_opaque and materials.drp_gi_diffuse_mask)
	-- Inspect both queued passes after submission to catch reused mutable constants.
	assert(#shadow_draws == 10)
	for i, predicate in ipairs({ "drp_cluster_opaque", "model", "drp_cluster_moving", "drp_cluster_mask", "drp_gi_receiver_skinned" }) do
		local sun, spot = shadow_draws[i], shadow_draws[i+5]
		assert(sun[1] == predicate and spot[1] == predicate and sun[2] == spot[2])
		assert(sun[3].gi_shadow_mode.x == 0 and spot[3].gi_shadow_mode.x == 1)
	end
	assert(shadow_draws[1][2] == "drp_gi_depth_opaque" and shadow_draws[2][2] == "drp_gi_depth_opaque")
	assert(shadow_draws[3][2] == "drp_gi_depth_opaque")
	assert(shadow_draws[4][2] == "drp_gi_depth_mask" and shadow_draws[5][2] == "drp_gi_depth_skinned")
	assert(gi_settings.x == 1 and gi_settings.z == 1 and gi_settings.w == 1)
	local last = #calls
	assert(calls[last - 3].name == "drp_gi_sources" and calls[last - 3].x == 313)
	assert(calls[last - 2].name == "drp_gi_groups" and calls[last - 2].x == 3)
	local gather = calls[last - 1]
	assert(gather.name == "drp_gi_diffuse" and gather.x == 32768 and gather.y == 2)
	assert(gather.gains.x == 0 and gather.gains.y == 2 and gather.gains.z == 0.25)
	assert(calls[last].name == "drp_gi_filter" and gi_motion.x == 0)
	assert(calls[last].filter_params.x == 0)
	assert(materials.drp_gi_diffuse_skinned and pipeline.get_feature_diagnostics("gi").diffuse_only)

	-- Default materials and GUI behavior stay unchanged until requested.
	assert(lookup.z == 0 and not materials.drp_gi_adaptive_model)
	assert(ui_draws[#ui_draws] == "drp_debug_overlay" and not table.concat(ui_draws):find("gui"))
	assert(not pipeline.get_feature_diagnostics("gi").adaptive)
	pipeline.on_message("drp_debug_command", {command="set", view="gi.receivers"})
	pipeline.on_message("drp_debug_command", {command="set_control", id="gi.adaptive", value=true})
	materials = {}
	frame()
	assert(gi_settings.y == 3 and gi_settings.w == 0 and lookup.z == 1)
	assert(materials.drp_gi_diffuse_opaque and materials.drp_gi_diffuse_mask and materials.drp_gi_diffuse_model)
	assert(materials.drp_gi_diffuse_skinned and not materials.drp_gi_model)
	assert(gloss.x == 0 and not targets.drp_probe_atlas and not targets.drp_gi_layers)
	assert(pipeline.get_feature_diagnostics("gi").adaptive)
	assert(pipeline.set_feature_property("gi.edge_limit", 0.5))
	frame()
	assert(lookup.z == 0.5)
	assert(pipeline.set_feature_property("gi.edge_limit", 4))
	frame()
	assert(lookup.z == 127/32)
	assert(pipeline.set_feature_property("gi.edge_limit", 0))
	materials = {}
	frame()
	assert(lookup.z == 0 and materials.drp_gi_diffuse_opaque)
	assert(pipeline.set_runtime_overrides({lighting={gi_surface=false, gi_edge_limit=1}}))
	frame()
	assert(lookup.z == 0 and gi_settings.z == 0)
	pipeline.on_message("drp_debug_command", {command="reset"})
	pipeline.on_message("drp_debug_command", {command="reset_control", id="gi.adaptive"})
	assert(pipeline.set_feature_property("gi.surface", true))
	frame()
	assert(gi_settings.y == 0 and gi_settings.w == 1 and lookup.z == 0)

	-- The reflection pass uses the current world camera position and a single
	-- indirect roughness. Direct and diffuse inspection skip the extra work.
	assert(gloss.x == 0 and calls[#calls-1].eye.w == 0)
	assert(pipeline.set_feature_property("gi.specular", true))
	assert(pipeline.set_feature_property("gi.roughness", 0.6))
	frame()
	local eye = calls[#calls-1].eye
	assert(not pipeline.get_feature_diagnostics("gi").diffuse_only)
	assert(calls[#calls-1].name == "drp_gi_gather")
	assert(eye.x == 4 and eye.y == 2 and eye.z == -3 and eye.w == 2 and gloss.w == 0.6 and gloss.x == 1)
	pipeline.on_message("drp_debug_command", {command="set", view="gi.specular"})
	frame()
	assert(gi_settings.y == 4 and gloss.y == 16 and calls[#calls].name == "drp_gi_filter")
	assert(pipeline.set_feature_property("gi.roughness", 0))
	assert(pipeline.set_feature_property("gi.directions", false))
	frame()
	assert(calls[#calls-1].eye.w == 1 and gloss.w == 0)
	assert(pipeline.set_feature_property("gi.directions", true))
	for mode = 0, 2 do
		assert(pipeline.set_feature_property("gi.reconstruction", mode))
		frame()
		assert(gloss.z == mode and gloss.x == 1)
	end
	-- Probes sample the capture in the fragment shader. No specular
	-- link gather should happen until we select normal correction again.
	for mode = 3, 6 do
		assert(pipeline.set_feature_property("gi.reconstruction", mode))
		frame()
		assert(gloss.x == mode and calls[#calls].eye.w == 0)
		assert(materials.drp_gi_probe_opaque and materials.drp_gi_probe_mask and materials.drp_gi_probe_model)
		assert(materials.drp_gi_probe_skinned)
	end
	-- Relight after the patch source pass, before the filter reuses its inputs.
	test_graph.probe_texels = 2*3*6*18*18
	frame()
	local relight = calls[#calls-2]
	assert(calls[#calls-3].name == "drp_gi_sources" and calls[#calls-3].eye.w == -1)
	assert(relight.name == "drp_gi_relight" and relight.x == 183)
	assert(relight.sky.x == 0 and relight.range.x == 0 and relight.range.y == test_graph.probe_texels)
	-- Three diffuse gathers reuse the original source. Only the last one
	-- needs reflection data, and the atlas is relit exactly once.
	assert(pipeline.set_feature_property("gi.bounces", 3))
	frame()
	local sequence = {"sources", "groups", "diffuse", "rebounce", "groups", "diffuse", "rebounce", "relight", "groups", "diffuse"}
	for i, name in ipairs(sequence) do
		assert(calls[#calls-#sequence+i].name == "drp_gi_" .. name)
	end
	assert(calls[#calls-8].iteration.x == 0)
	assert(calls[#calls-6].iteration.x == 1 and calls[#calls-6].iteration.y == 3)
	assert(calls[#calls-3].iteration.x == 2)
	assert(calls[#calls-1].iteration.x == 2 and calls[#calls].eye.w == -1)
	assert(pipeline.set_feature_property("gi.enabled", false))
	frame()
	assert(pipeline.get_feature_diagnostics("gi").bounces == 1)
	for _, call in ipairs(calls) do assert(call.name ~= "drp_gi_rebounce") end
	assert(pipeline.set_feature_property("gi.enabled", true))
	assert(pipeline.set_feature_property("gi.bounces", 1))
	pipeline.on_message("gi_lighting", { base = 0.5, a = 2, b = 0.25 })
	frame()
	assert(calls[#calls-2].sky.x == 0.5 and calls[#calls-2].sky.y == 0)
	-- RPL1 and unprojected cubes keep the original lookup. RPL2 boxes
	-- use the filtered patch light even for the isolated specular view.
	assert(pipeline.set_feature_property("gi.reconstruction", 5))
	frame()
	assert(probe_sky.w == 0 and calls[#calls].name == "drp_gi_diffuse")
	test_graph.probe_has_sky = true
	for mode = 3, 6 do
		assert(pipeline.set_feature_property("gi.reconstruction", mode))
		frame()
		local projected = mode == 4 or mode == 5
		assert(probe_sky.x == 0.5 and probe_sky.w == (projected and 1 or 0))
		assert(calls[#calls].name == (projected and "drp_gi_filter" or "drp_gi_diffuse"))
	end
	assert(gloss.z == 0)
	test_graph.probe_emission = true
	for _, scale in ipairs({1, 0, 2}) do
		assert(pipeline.set_feature_property("gi.probe_emission", scale))
		frame()
		assert(gloss.z == scale and calls[#calls-2].sky.x == 0.5)
	end
	pipeline.on_message("gi_lighting", { probe_emission = 0, base = 1 })
	frame()
	assert(gloss.z == 0 and calls[#calls-2].sky.x == 1)
	assert(probe_depth.x == 0)
	test_graph.probe_depth = true
	assert(pipeline.set_feature_property("gi.reconstruction", 5))
	for _, mode in ipairs({2, 1, 0, 3}) do
		assert(pipeline.set_feature_property("gi.probe_depth", mode))
		frame()
		assert(gloss.x == 5 and probe_depth.x == mode and probe_sky.w == 1)
	end
	-- A missing fullscreen bridge or half-allocated target must leave
	-- local probe reflection and the diffuse solve available.
	assert(pipeline.set_feature_property("gi.reconstruction", 9))
	frame()
	assert(gloss.x == 5 and not targets.drp_gi_layers)
	assert(not pipeline.get_feature_diagnostics("gi").half_ssr)
	drp_native.submit_fullscreen = function(path)
		return path:find("/hybrid_") ~= nil or path == "/drp/features/gi/atlas.materialc"
	end
	fail_blur = true
	frame()
	assert(gloss.x == 5 and not targets.drp_gi_layers and not targets.drp_gi_half_hits)
	fail_blur = false
	width = width + 1
	frame()
	assert(targets.drp_gi_layers == width and targets.drp_gi_half_hits == math.ceil(width/2))
	assert(targets.drp_gi_half_blur == targets.drp_gi_half_hits)
	local background = capture_clear[graphics.BUFFER_TYPE_COLOR0_BIT]
	assert(background.z == 0.7 and background.w == 0 and capture_clear[graphics.BUFFER_TYPE_DEPTH_BIT] == 1)
	assert(table.concat(half_draws,",") == "drp_gi_hybrid_trace,drp_gi_hybrid_blur,drp_gi_hybrid_resolve")
	assert(materials.drp_gi_hybrid_opaque and materials.drp_gi_hybrid_mask)
	assert(materials.drp_gi_hybrid_model and materials.drp_gi_hybrid_skinned)
	assert(not materials.drp_gi_rough_local_opaque and not materials.drp_gi_rough_opaque and not materials.drp_gi_atlas_opaque)
	assert(gloss.x == 5 and calls[#calls-3].name == "drp_gi_relight")
	assert(pipeline.get_feature_diagnostics("gi").half_ssr)
	assert(materials.drp_gi_probe_atlas and probe_depth.y == 1/(4*7*18))
	assert(pipeline.get_feature_diagnostics("gi").probe_atlas_bytes == 108*4*7*18*8)
	width = width - 1
	frame()
	assert(targets.drp_gi_layers == width and targets.drp_gi_half_hits == width/2)
	assert(pipeline.set_feature_property("gi.roughness", 0.6))
	frame()
	assert(not targets.drp_gi_layers and not targets.drp_gi_half_hits and not targets.drp_gi_half_blur)
	assert(gloss.x == 5 and #half_draws == 6)
	assert(pipeline.set_feature_property("gi.roughness", 0))
	test_graph.glossy_bounds = {}
	frame()
	local diag = pipeline.get_feature_diagnostics("gi")
	assert(diag.half_ssr_reason == "no glossy receivers in view" and diag.half_ssr_bytes == 0)
	assert(targets.drp_probe_atlas and gloss.x == 5)
	for _, layout in ipairs({ {32, 108, 1048}, {64, 198, 1560} }) do
		test_graph.polished_side = layout[1]
		frame()
		assert(targets.drp_probe_atlas == layout[2])
		assert(atlas_params.x == layout[2] and atlas_params.y == layout[3] and atlas_params.z == 4*7*18)
		assert(probe_depth.z == 1/layout[2] and probe_depth.y == 1/layout[3] and probe_depth.w == 4*7*18)
		assert(pipeline.get_feature_diagnostics("gi").probe_atlas_bytes == layout[2]*layout[3]*8)
	end
	test_graph.polished_side = nil
	test_graph.glossy_bounds = nil
	check_glossy_bounds()
	drp_native.submit_fullscreen = nil
	test_graph.probe_depth = nil
	assert(pipeline.set_feature_property("gi.reconstruction", 6))
	frame()
	test_graph.probe_emission = nil
	pipeline.on_message("gi_lighting", { base = 0, a = 2, b = 0.25 })
	assert(calls[#calls-1].name == "drp_gi_groups" and calls[#calls].name == "drp_gi_diffuse")
	assert(pipeline.set_feature_property("gi.reconstruction", 1))
	frame()
	assert(calls[#calls-3].name == "drp_gi_sources" and calls[#calls-3].eye.w == 2)
	test_graph.probe_texels = nil
	-- A partial allocation must leave normal-aware links available.
	assert(pipeline.set_feature_property("gi.reconstruction", 7))
	fail_hit = true
	frame()
	assert(gloss.x == 1 and gloss.z == 1)
	assert(not targets.drp_gi_source and not targets.drp_gi_hits and not targets.drp_gi_filtered)
	fail_hit = false
	local original_width = width
	for mode = 7, 8 do
		width = width + 16
		reflection_draws = {}
		assert(pipeline.set_feature_property("gi.reconstruction", mode))
		frame()
		assert(targets.drp_gi_source == width and targets.drp_gi_hits == width and targets.drp_gi_filtered == width)
		assert(#reflection_draws == 4 and reflection_draws[1] == -1 and reflection_draws[2] == -2)
		assert(reflection_draws[3] == -3 and reflection_draws[4] == mode - 6)
		assert(gloss.x == mode - 7 and (mode == 7 or gloss.z == 1))
	end
	width = original_width
	assert(pipeline.set_feature_property("gi.reconstruction", 1))
	assert(pipeline.set_feature_property("gi.ramp", true))
	frame()
	assert(calls[#calls-1].eye.w == 2 and gloss.w == -1)
	-- Adaptive smoothing changes only the existing filter pass and follows its master switch.
	assert(pipeline.set_feature_property("gi.adaptive_filter", true))
	frame()
	assert(calls[#calls].name == "drp_gi_filter" and calls[#calls].filter_params.x == 1)
	-- Failed allocations must leave the existing filter usable and
	-- avoid retrying each frame. Disabling both options permits a retry.
	do
		local create = drp_native.create_storage_buffer
		local attempts = 0
		drp_native.create_storage_buffer = function()
			attempts = attempts + 1
			return nil, "test allocation failure"
		end
		assert(pipeline.set_feature_property("gi.multiscale", true))
		frame()
		frame()
		assert(attempts == 1 and calls[#calls].name == "drp_gi_filter")
		assert(pipeline.get_feature_diagnostics("gi").denoise_error == "test allocation failure")
		assert(pipeline.set_feature_property("gi.multiscale", false))
		frame()
		drp_native.create_storage_buffer = create
	end
	-- Two extra strides share one scratch buffer. Only the last pass
	-- can advance history and a skipped solve must force a fresh seed.
	assert(not test_graph.buffers[12])
	assert(pipeline.set_feature_property("gi.multiscale", true))
	frame()
	local scratch = test_graph.buffers[12]
	-- Source-only rows participate in all bounces but need no filter or history.
	assert(buffers[scratch] == test_graph.receivers * 32)
	for i = #calls-2, #calls do assert(calls[i].x == 600) end
	assert(calls[#calls-2].name == "drp_gi_filter")
	assert(calls[#calls-1].name == "drp_gi_denoise" and calls[#calls-1].denoise.x == 2)
	assert(calls[#calls].denoise.x == 4 and calls[#calls].denoise.y == 0)
	assert(pipeline.set_feature_property("gi.temporal", true))
	frame()
	assert(calls[#calls].denoise.y == 1)
	frame()
	assert(calls[#calls].denoise.y == 2 and calls[#calls-1].denoise.y == 0)
	assert(pipeline.set_feature_property("gi.multiscale", false))
	frame()
	assert(calls[#calls-1].name == "drp_gi_filter")
	assert(calls[#calls].denoise.x == 0 and calls[#calls].denoise.y == 1)
	frame()
	assert(calls[#calls].denoise.y == 2 and test_graph.buffers[12] == scratch)
	assert(pipeline.set_feature_property("gi.filter", false))
	frame()
	assert(calls[#calls].name == "drp_gi_gather" and gi_settings.w == 0)
	assert(pipeline.set_feature_property("gi.filter", true))
	frame()
	assert(calls[#calls].denoise.y == 1)
	assert(pipeline.set_feature_property("gi.temporal", false))
	assert(pipeline.set_feature_property("gi.adaptive_filter", false))
	assert(pipeline.set_feature_property("gi.ramp", false))
	for _, view in ipairs({"gi.direct", "gi.indirect"}) do
		pipeline.on_message("drp_debug_command", {command="set", view=view})
		frame()
		assert(gloss.x == 0 and calls[#calls].eye.w == 0)
	end
	pipeline.on_message("drp_debug_command", {command="reset"})
	assert(pipeline.set_feature_property("gi.specular", false))
	frame()
	assert(gloss.x == 0 and gi_settings.y == 0)

	-- Each proxy gathers six directions before the patch filter reuses its inputs.
	local function submit(actors, count, waiting, fallback)
		pipeline.on_message("gi_proxies", { actors = actors, waiting = waiting })
		local grid = frame()
		local info = pipeline.get_feature_diagnostics("gi")
		assert(info.proxies == count and gi_motion.x == count)
		local i = #calls
		assert(calls[i].name == "drp_gi_filter")
		if count > 0 and not fallback then
			local mask = calls[i-1]
			local xy = grid.grid_x * grid.grid_y
			assert(mask.name == "drp_gi_proxy_clusters" and mask.x == math.ceil(xy / 64) and mask.y == grid.grid_z)
			assert(mask.proxy_grid.w == count and info.proxy_mask_bytes == 4 * xy * grid.grid_z)
			assert(proxy_culling == 1)
			i = i-1
		else
			assert(info.proxy_mask_bytes == 0 and proxy_culling == 0)
			assert(calls[i-1].name ~= "drp_gi_proxy_clusters")
		end
		if count == 0 then
			assert(calls[i-1].name == "drp_gi_diffuse")
			return
		end
		assert(calls[i-4].name == "drp_gi_groups")
		assert(calls[i-3].name == "drp_gi_diffuse" and calls[i-3].gains.w == count)
		assert(calls[i-2].name == "drp_gi_compact" and calls[i-2].x == 313)
		local gather = calls[i-1]
		assert(gather.name == "drp_gi_actors" and gather.x == count and gather.y == 6)
		return gather.actors
	end
	local ball = { sphere = vmath.vector4(2, 1, 0, 0.5), albedo = vmath.vector4(1, 0, 0, 1), owner = 42 }
	local limb = { sphere = ball.sphere, albedo = ball.albedo, owner = 7, skinned = true, reach = 2, weight = 0.5 }
	pipeline.on_message("gi_lighting", { reflect = false })
	-- A failed optional allocation must preserve the original eight-slot path.
	local resize = drp_native.resize_storage_buffer
	drp_native.resize_storage_buffer = function() return false end
	submit({ball}, 1, nil, true)
	drp_native.resize_storage_buffer = resize
	local pose = submit({ball}, 1)
	assert(gi_motion.y == 0 and gi_motion.z == 1)
	assert(pose.gi_poses[2].w == 42 and pose.gi_support[1].z == 1 and ball.albedo.w == 1)
	-- Direct emitter light remains active when its propagated light is off.
	-- The isolated pass must mute fixed groups and the other live lights.
	assert(gi_motion.w == 0 and calls[#calls-6].transfer.x == 0)
	local lamp = { sphere = ball.sphere, albedo = limb.albedo, emission = vmath.vector4(6, .2, 0, 0),
		owner = 7, weight = .5 }
	pose = submit({ball,lamp}, 2)
	local transfer = calls[#calls-6].transfer
	assert(transfer.x == 2 and transfer.y == 0 and transfer.z == 1 and gi_motion.w == 2)
	assert(pose.gi_emission[1].w == 0 and pose.gi_emission[2].x == 3 and pose.gi_emission[2].y == .1)
	assert(pipeline.set_feature_property("gi.emission_bounce", false))
	pipeline.on_message("drp_debug_command", {command="set", view="gi.emitters"})
	pose = submit({lamp}, 1)
	transfer = calls[#calls-6].transfer
	assert(transfer.x == 1 and transfer.y == 1 and transfer.z == 0 and gi_settings.y == 6)
	assert(pose.gi_emission[1].x == 3 and calls[#calls-4].gains.y == 0)
	assert(pipeline.set_feature_property("gi.emission_bounce", true))
	pipeline.on_message("drp_debug_command", {command="set", view="gi.emission"})
	pose = submit({lamp}, 1)
	assert(gi_settings.y == 5 and gi_motion.y == 0 and calls[#calls-6].transfer.z == 1)
	assert(calls[#calls-4].gains.x == 0 and calls[#calls-4].gains.z == 0)
	pipeline.on_message("drp_debug_command", {command="reset"})
	pose = submit({ball}, 1)
	assert(calls[#calls-6].transfer.x == 0 and pose.gi_emission[1].w == 0 and gi_settings.y == 0)
	assert(submit({{sphere=ball.sphere, albedo=ball.albedo, emission=vmath.vector4(-1,0,0,0)}},1).gi_poses[2].w == 42)
	-- Reject the entire update including an otherwise valid first entry.
	assert(submit({limb, {}}, 1).gi_poses[2].w == 42)
	assert(submit({{sphere = ball.sphere, albedo = ball.albedo, weight = 0}}, 1).gi_poses[2].w == 42)
	pipeline.on_message("gi_lighting", { block = false })
	pose = submit({ball, limb, limb, limb, limb, limb, limb, limb}, 8, 16)
	local info = pipeline.get_feature_diagnostics("gi")
	assert(info.waiting == 16 and info.proxy_limit == 8 and info.debug_note:find("8/8"))
	assert(gi_motion.y == 1 and gi_motion.z == 0)
	assert(pose.gi_poses[16].w == 7 and pose.gi_support[8].z == -0.5)
	submit({ball, ball, ball, ball, ball, ball, ball, ball, ball}, 8)
	submit({}, 0)
	assert(gi_motion.w == 0 and calls[#calls-3].transfer.x == 0)
	assert(pipeline.get_feature_diagnostics("gi").waiting == 0)
	pipeline.on_message("gi_lighting", {})
	assert(pipeline.set_runtime_overrides({ lighting = { gi_enabled = false } }))
	materials = {}
	frame()
	assert(gi_settings.x == 0 and gi_settings.w == 0)
	assert(calls[#calls].name == "drp_gi_diffuse" and calls[#calls].gains.y == 1)
	assert(materials.drp_gi_depth_opaque and materials.drp_gi_depth_mask and materials.drp_gi_diffuse_opaque)
	assert(pipeline.set_quality("low"))
	materials = {}
	frame()
	assert(#calls == 0 and not materials.drp_gi_diffuse_opaque and not materials.drp_gi_depth_mask)
	pipeline.finalize()
	assert(not next(targets) and count_buffers() == 0)
	-- A matte view must not allocate a scene capture. When SSR resumes,
	-- reuse the hits target only after blur, even on odd viewport sizes.
	probe_updates = "staggered"
	half_rough, half_draws, materials = "1", {}, {}
	drp_native.submit_fullscreen = function() return true end
	width, height = width+1, height+1
	start()
	test_graph.probe_depth, test_graph.probe_has_sky = true, true
	test_graph.probe_emission, test_graph.probe_texels = true, 4*3*6*18*18
	test_graph.glossy_bounds = {}
	test_graph.selection_offset, test_graph.selection_cells = 4096, 32
	assert(pipeline.set_feature_property("gi.specular", true))
	assert(pipeline.set_feature_property("gi.reconstruction", 9))
	assert(pipeline.set_feature_property("gi.probe_depth", 3))
	frame()
	local info = pipeline.get_feature_diagnostics("gi")
	assert(info.selection_cells == 32 and info.probes_refreshed == 4)
	assert(info.atlas_only and not info.half_rough and not info.half_ssr and info.half_ssr_bytes == 0)
	assert(#half_draws == 0 and not targets.drp_gi_layers and targets.drp_probe_atlas)
	assert(materials.drp_gi_atlas_opaque and materials.drp_gi_atlas_mask)
	assert(materials.drp_gi_atlas_model and materials.drp_gi_atlas_skinned)
	test_graph.glossy_bounds = nil
	frame()
	local pixels = math.ceil(width/2)*math.ceil(height/2)
	info = pipeline.get_feature_diagnostics("gi")
	assert(info.probe_updates == "staggered" and info.probes_refreshed == 0)
	for _, call in ipairs(calls) do assert(call.name ~= "drp_gi_relight") end
	assert(info.half_rough and info.rough_resolution == "half" and info.half_ssr and not info.atlas_only)
	assert(info.half_ssr_bytes == 24*width*height+16*pixels)
	assert(materials.drp_gi_rough_local_opaque and materials.drp_gi_rough_local_mask)
	assert(materials.drp_gi_rough_model and materials.drp_gi_rough_skinned)
	assert(table.concat(half_draws,",") == "drp_gi_hybrid_trace,drp_gi_hybrid_blur,drp_gi_rough,drp_gi_rough_resolve")
	assert(not bound.gi_hits and not bound.gi_rough and not targets.drp_gi_half_rough)
	-- Only static capture materials specialize. Rebuild the masks on
	-- resize even if the actor has not moved, and clear the flag on reuse.
	pipeline.on_message("gi_proxies", { actors = {ball} })
	for _, case in ipairs({
		{ true, false, "bounce" }, { false, true, "block" },
		{ false, false, "local" }, { true, true, "full" },
	}) do
		materials = {}
		pipeline.on_message("gi_lighting", { reflect = case[1], block = case[2] })
		local grid = frame()
		local gi = pipeline.get_feature_diagnostics("gi")
		local prefix = "drp_gi_rough_" .. (case[3] == "full" and "" or case[3] .. "_")
		assert(gi.receiver_effect == case[3] and materials[prefix.."opaque"] and materials[prefix.."mask"])
		assert(materials.drp_gi_rough_model and materials.drp_gi_rough_skinned)
		local active = case[1] or case[2]
		assert(proxy_culling == (active and 1 or 0))
		assert(gi.proxy_mask_bytes == (active and 4*grid.grid_x*grid.grid_y*grid.grid_z or 0))
		if case[3] == "bounce" then width = width + 128 end
		if case[3] == "block" then width = width - 128 end
	end
	pipeline.on_message("gi_proxies", { actors = {} })
	pipeline.on_message("gi_lighting", {})
	frame()
	assert(proxy_culling == 0)
	materials = {}
	-- A cached relight can still require a new atlas when the
	-- polished emitter gain changes. Unchanged frames reuse it.
	assert(pipeline.set_feature_property("gi.probe_emission", 0.25))
	frame()
	assert(materials.drp_gi_probe_atlas and atlas_params.w == 0.25)
	assert(pipeline.get_feature_diagnostics("gi").probes_refreshed == 0)
	materials = {}
	frame()
	assert(not materials.drp_gi_probe_atlas)
	-- Changing the solve invalidates all probes, even if the sun is still.
	for _, count in ipairs({4, 1}) do
		assert(pipeline.set_feature_property("gi.bounces", count))
		frame()
		assert(pipeline.get_feature_diagnostics("gi").probes_refreshed == 4)
		frame()
		assert(pipeline.get_feature_diagnostics("gi").probes_refreshed == 0)
	end
	-- One continuous update, followed by a stopped frame, covers each half once.
	pipeline.on_message("gi_probe_dirty", { continuous = true })
	for i = 0, 1 do
		frame()
		local refreshed = false
		for _, call in ipairs(calls) do
			if call.name == "drp_gi_relight" then
				assert(call.range.x == i*11664 and call.range.y == 11664 and call.x == 183)
				refreshed = true
			end
		end
		assert(refreshed)
	end
	frame()
	assert(pipeline.get_feature_diagnostics("gi").probes_refreshed == 0)
	pipeline.on_message("gi_probe_dirty", {})
	frame()
	assert(pipeline.get_feature_diagnostics("gi").probes_refreshed == 4)
	-- The first half contains one 0.20 lobe. The second half contains a
	-- complete pair. Each batch starts at the preceding polished offset.
	do
		local size = 6*34*34
		test_graph.polished_side, test_graph.polished_levels = 32, 3
		test_graph.polished_offsets = { [0] = 0, size, size, size, 3*size }
		test_graph.probe_texels = 4*5832 + 3*size
		pipeline.on_message("gi_probe_dirty", { continuous = true })
		for i = 0, 1 do
			frame()
			assert(atlas_params.y == 4*7*18 + 3*2*34)
			local updated = false
			for _, call in ipairs(calls) do
				if call.name == "drp_gi_relight" then
					local length = 11664 + (i+1)*size
					assert(call.range.x == i*11664 and call.range.y == length)
					assert(call.range.z == 11664 and call.range.w == i*size)
					assert(call.x == math.ceil(length/64))
					updated = true
				end
			end
			assert(updated)
		end
		test_graph.polished_side, test_graph.polished_levels, test_graph.polished_offsets = nil, nil, nil
		test_graph.probe_texels = 4*5832
	end
	probe_updates = nil
	-- A non-selective depth mode keeps the original hybrid materials.
	materials, half_draws = {}, {}
	assert(pipeline.set_feature_property("gi.probe_depth", 2))
	frame()
	assert(targets.drp_gi_half_hits and materials.drp_gi_hybrid_opaque)
	assert(not pipeline.get_feature_diagnostics("gi").half_rough)
	assert(#half_draws == 3)
	assert(pipeline.set_feature_property("gi.probe_depth", 3))
	test_graph.glossy_bounds = {}
	frame()
	assert(not targets.drp_gi_layers and not targets.drp_gi_half_hits and not targets.drp_gi_half_blur)
	assert(pipeline.get_feature_diagnostics("gi").atlas_only)
	pipeline.finalize()
	assert(not next(targets) and count_buffers() == 0)
	-- Snapshot the static MRT before both actor families. Reuse the blur
	-- texture without ever sampling it while it is a render target.
	layers, layer_order, half_draws = "1", {}, {}
	start()
	test_graph.probe_depth, test_graph.probe_has_sky = true, true
	test_graph.probe_emission, test_graph.probe_texels = true, 4*3*6*18*18
	assert(pipeline.set_feature_property("gi.specular", true))
	assert(pipeline.set_feature_property("gi.reconstruction", 9))
	assert(pipeline.set_feature_property("gi.probe_depth", 3))
	frame()
	info = pipeline.get_feature_diagnostics("gi")
	assert(info.ssr_layers and info.ssr_feather and info.half_ssr_bytes == 24*width*height+16*pixels)
	assert(table.concat(layer_order,",") == "drp_cluster_opaque,drp_cluster_mask,model,snapshot,drp_cluster_moving,drp_gi_receiver_skinned")
	assert(half_draws[1] == "drp_gi_hybrid_background" and not bound.gi_background)
	layer_order = nil
	-- A missing snapshot program keeps single-layer SSR available.
	drp_native.submit_fullscreen = function(path) return not path:find("hybrid_background") end
	frame()
	info = pipeline.get_feature_diagnostics("gi")
	assert(info.half_ssr and not info.ssr_layers)
	pipeline.finalize()
	assert(not next(targets) and count_buffers() == 0)
	drp_native.submit_fullscreen = function() return true end
	layers = nil
	-- The explicit setting wins over the legacy flag, including "off".
	for _, resolution in ipairs({ "quarter", "adaptive", "off", "invalid" }) do
		rough_resolution, half_draws = resolution, {}
		start()
		test_graph.probe_depth, test_graph.probe_has_sky = true, true
		test_graph.probe_emission, test_graph.probe_texels = true, 4*3*6*18*18
		assert(pipeline.set_feature_property("gi.specular", true))
		assert(pipeline.set_feature_property("gi.reconstruction", 9))
		assert(pipeline.set_feature_property("gi.probe_depth", 3))
		frame()
		info = pipeline.get_feature_diagnostics("gi")
		local expected = resolution == "invalid" and "off" or resolution
		assert(info.rough_resolution == expected and not info.half_rough)
		assert(#half_draws == (expected == "off" and 3 or 4))
		assert(info.half_ssr_bytes == 24*width*height+16*pixels)
		pipeline.finalize()
		assert(not next(targets) and count_buffers() == 0)
	end
	rough_resolution = nil
	-- GI presets leave the global renderer quality alone. Loading a preset
	-- cannot turn reflections on for a diffuse-only project.
	for _, name in ipairs({ "standard", "high", "ultra", "unknown" }) do
		gi_profile = name
		start()
		test_graph.probe_depth, test_graph.probe_has_sky = true, true
		test_graph.probe_emission, test_graph.probe_texels = true, 4*3*6*18*18
		frame()
		info = pipeline.get_feature_diagnostics("gi")
		assert(not info.specular and info.half_ssr_bytes == 0 and info.probe_atlas_bytes == 0)
		if name == "unknown" then
			assert(info.profile == "custom" and info.bounces == 1 and info.updates == "always")
			assert(not info.filter and not info.temporal)
		else
			assert(info.profile == name and info.updates == "auto" and info.selection_bytes == 0)
			assert(info.filter and info.adaptive_filter and info.multiscale and info.temporal)
			assert(info.bounces == (name == "standard" and 2 or 4))
			half_draws, materials = {}, {}
			assert(pipeline.set_feature_property("gi.specular", true))
			frame()
			info = pipeline.get_feature_diagnostics("gi")
			assert(info.reconstruction == (name == "standard" and 5 or 9))
			assert(info.probe_atlas_bytes > 0 and info.half_ssr == (name ~= "standard"))
			assert(info.half_rough)
			if name == "standard" then
				assert(info.probe_pass_bytes == 20*width*height+8*math.ceil(width/2)*math.ceil(height/2))
				assert(materials.drp_gi_half_probe_local_opaque and materials.drp_gi_half_probe_local_mask)
				assert(materials.drp_gi_half_probe_model and materials.drp_gi_half_probe_skinned)
				assert(table.concat(half_draws,",") == "drp_gi_rough,drp_gi_rough_resolve")
				assert(not targets.drp_gi_half_blur and not bound.gi_z and not bound.gi_hits)
				width = width+2
				frame()
				assert(targets.drp_gi_half_hits == math.ceil(width/2))
				-- At unchanged dimensions, debug mode changes must still
				-- rebuild the layer layout and release the SSR blur target.
				assert(pipeline.set_feature_property("gi.reconstruction", 9))
				frame()
				local switched = pipeline.get_feature_diagnostics("gi")
				assert(switched.half_ssr and switched.probe_pass_bytes == 0 and targets.drp_gi_half_blur)
				assert(pipeline.set_feature_property("gi.reconstruction", 5))
				frame()
				assert(not targets.drp_gi_half_blur and pipeline.get_feature_diagnostics("gi").probe_pass_bytes > 0)
				fail_half_hits = true
				width = width-2
				frame()
				switched = pipeline.get_feature_diagnostics("gi")
				assert(switched.atlas_only and switched.probe_pass_bytes == 0 and not targets.drp_gi_layers)
				fail_half_hits = false
			else
				assert(info.probe_pass_bytes == 0)
			end
			assert(info.ssr_layers == (name == "ultra"))
			assert(info.half_ssr or info.half_ssr_bytes == 0)
		end
		pipeline.finalize()
		assert(not next(targets) and count_buffers() == 0)
	end
	-- Low-memory Standard uses the same atlas without any screen targets.
	gi_profile, probe_half = "standard", "0"
	start()
	test_graph.probe_depth, test_graph.probe_has_sky = true, true
	test_graph.probe_emission, test_graph.probe_texels = true, 4*3*6*18*18
	assert(pipeline.set_feature_property("gi.specular", true))
	frame()
	info = pipeline.get_feature_diagnostics("gi")
	assert(info.atlas_only and not info.half_rough and info.probe_pass_bytes == 0)
	assert(not targets.drp_gi_layers and not targets.drp_gi_half_hits)
	pipeline.finalize()
	assert(not next(targets) and count_buffers() == 0)
	gi_profile, probe_half = nil, nil
	width, height = width-1, height-1
	half_rough, drp_native.submit_fullscreen = nil, nil
	-- The first dispatch checks native lights before a source can write
	-- anything. Explicit invalidation also works without reflection probes.
	gi_updates, probe_updates = "auto", "dirty"
	start()
	local function update_frame(expected)
		frame()
		local checked = false
		for _, call in ipairs(calls) do
			if call.name == "drp_gi_update" then
				assert(not checked and call.x == 1 and call.update.x == expected)
				checked = true
			elseif call.name == "drp_gi_sources" then
				assert(checked)
				return
			end
		end
		error("missing source pass")
	end
	update_frame(0)
	update_frame(1)
	local cached = pipeline.get_feature_diagnostics("gi")
	assert(cached.updates == "auto" and cached.snapshot_bytes == 4100 and cached.probe_updates == "always")
	pipeline.on_message("gi_probe_dirty", { continuous = true })
	update_frame(0)
	update_frame(1)
	pipeline.on_message("gi_lighting", { base = 0.25 })
	update_frame(0)
	update_frame(1)
	pipeline.finalize()
	assert(not next(targets) and count_buffers() == 0)
	-- Selection builds the reverse index once, including transport-only
	-- rows. Its gather must visit the same four iterations as full transfer.
	gi_updates = "selective"
	start()
	assert(pipeline.set_feature_property("gi.bounces", 4))
	local function selective_frame(build, allow)
		frame()
		local phases, steps, update = 0, 0, false
		for i, call in ipairs(calls) do
			if call.name == "drp_gi_invert" then
				assert(not update and call.build.x == phases and call.build.y == 40000*64)
				assert(call.x == ({20000, 40000, 2, 40000})[phases+1])
				phases = phases+1
			elseif call.name == "drp_gi_update" then
				assert(call.update.y == allow)
				update = true
			elseif call.name == "drp_gi_selective" then
				assert(update and call.iteration.x == steps and call.iteration.w == 0.0001)
				assert(call.x == 32768 and call.y == 2)
				assert(calls[i-3].name == "drp_gi_groups")
				assert(calls[i-2].name == "drp_gi_changed" and calls[i-2].x == 3)
				assert(calls[i-1].name == "drp_gi_scatter" and calls[i-1].x == 17)
				steps = steps+1
			end
			assert(call.name ~= "drp_gi_gather" and call.name ~= "drp_gi_diffuse")
		end
		assert(phases == (build and 4 or 0) and steps == 4)
	end
	selective_frame(true, 0)
	selective_frame(false, 1)
	pipeline.on_message("gi_lighting", { base = 0.25 })
	selective_frame(false, 0)
	info = pipeline.get_feature_diagnostics("gi")
	assert(info.updates == "selective" and info.selection_bytes == 4*(2+73*40000+10*129))
	assert(buffers[test_graph.buffers[13]] == info.selection_bytes)
	pipeline.finalize()
	assert(not next(targets) and count_buffers() == 0)
	-- A device that cannot fit the index still gets whole-frame reuse.
	local capacity = limits.max_storage_buffer_range
	limits.max_storage_buffer_range = info.selection_bytes - 4
	start()
	update_frame(0)
	update_frame(1)
	info = pipeline.get_feature_diagnostics("gi")
	assert(info.updates == "auto" and info.selection_bytes == 0 and info.selection_error)
	assert(not test_graph.buffers[13])
	pipeline.finalize()
	limits.max_storage_buffer_range = capacity
	assert(not next(targets) and count_buffers() == 0)
	gi_updates, probe_updates = nil, nil
	-- Mixed DBR1 bindings keep the spatial index and adaptive hints. Even
	-- large bake tags must reach the vertex program exactly as a float.
	prebind, launch_view, binding_tag, hints = "1", "gi.prebound", 0, true
	start()
	assert(pipeline.set_feature_property("gi.adaptive", true))
	frame()
	assert(gi_settings.y == 7 and lookup.x == -34 and lookup.z > 0)
	assert(pipeline.get_feature_diagnostics("gi").prebound)
	pipeline.finalize()
	-- Legacy mesh-only bakes have no spatial index. Their positive tag
	-- must win over the new option, and older bakes lack adaptive hints.
	hints, draw_gui = false, "1"
	for _, tag in ipairs({0, 42}) do
		binding_tag, launch_view = tag, "gi.receivers"
		prebind = tag > 0 and "1" or "0"
		ui_draws, materials = {}, {}
		start()
		assert(pipeline.set_feature_property("gi.adaptive", true))
		frame()
		assert(gi_settings.y == 3 and materials.drp_gi_diffuse_model and lookup.x == tag and lookup.z == 0)
		assert(not pipeline.get_feature_diagnostics("gi").adaptive)
		assert(table.concat(ui_draws, ",") == "gui,drp_debug_overlay")
		pipeline.on_message("drp_debug_command", {command="reset"})
		frame()
		assert(gi_settings.y == 0, "launch view must only apply once")
		pipeline.finalize()
	end
	prebind = nil
	-- An optional volume runs between gather and filter, with or without
	-- enrolled proxies. Layout comes from disk, never from a mode message.
	local volume = require("drp.features.gi.volume")
	local load_volume = volume.load
	launch_view, volume_path = nil, "/test.dgv"
	renderer = "/drp/surface_gi.renderc"
	volume.load = function() error("unexpected volume load") end
	start()
	frame()
	local surface = pipeline.get_feature_diagnostics("gi")
	assert(surface.available and surface.volume_reason:find("/drp/drp.renderc", 1, true))
	assert(not surface.volume_sites and calls[#calls].name == "drp_gi_diffuse")
	pipeline.finalize()
	assert(count_buffers() == 0)
	renderer = "/drp/drp.renderc"
	for _, directional in ipairs({false, true}) do
		volume_models, hints, binding_tag = directional and "1" or "0", true, 0
		volume.load = function(data, path)
			assert(path == volume_path)
			data.sites, data.directional = 8, directional
			for i = 10, 11 do data.buffers[i] = drp_native.create_storage_buffer(16) end
		end
		materials = {}
		start()
		assert(pipeline.set_runtime_overrides({lighting={gi_filter=true}}))
		pipeline.on_message("gi_lighting", {base=.5, a=2, b=3})
		local function check(mode)
			frame()
			local i = #calls
			assert(calls[i].name == "drp_gi_filter")
			if mode == 3 then
				i = i-1
				assert(calls[i].name == "drp_gi_volume" and calls[i].x == 8)
			end
			local gather = calls[i-1]
			assert(gather.name == "drp_gi_diffuse" and gather.volume.x == mode)
			assert(gather.volume.y == (directional and 1 or 0))
			assert(gather.gains.x == .5 and gather.gains.y == 2 and gather.gains.z == 3)
			assert(calls[i-3].name == (directional and "drp_gi_volume_sources" or "drp_gi_sources"))
		end
		check(3)
		-- An L1 projection reads the final outgoing surface light. Mark
		-- directional data so it skips the legacy extra reflection.
		assert(pipeline.set_feature_property("gi.bounces", 2))
		frame()
		local projection = calls[#calls-1]
		assert(projection.name == "drp_gi_volume" and projection.volume.y == (directional and 2 or 0))
		assert(calls[#calls-2].name == "drp_gi_diffuse" and calls[#calls-4].name == "drp_gi_rebounce")
		assert(pipeline.set_feature_property("gi.bounces", 1))
		assert(pipeline.set_feature_property("gi.adaptive", true))
		frame()
		assert(materials.drp_gi_adaptive_opaque and lookup.z > 0)
		assert(materials[directional and "drp_gi_volume_model" or "drp_gi_model"])
		for _, mode in ipairs({1,2,3}) do
			pipeline.on_message("gi_volume_mode", {mode=mode, directional=not directional})
			pipeline.on_message("gi_volume_mode", {mode=2.7})
			check(mode)
		end
		pipeline.finalize()
		assert(count_buffers() == 0)
	end
	volume.load = function(data)
		data.buffers[10] = drp_native.create_storage_buffer(16)
		error("bad volume")
	end
	start()
	frame()
	assert(pipeline.get_feature_diagnostics("gi").volume_reason:find("bad volume"))
	assert(pipeline.get_feature_diagnostics("gi").available)
	pipeline.finalize()
	assert(count_buffers() == 0)
	volume.load = load_volume
	reader.load = load

	for _, name in ipairs({ "sys", "graphics", "vmath", "render", "camera", "drp_native", "hash" }) do
		_G[name] = saved[name]
	end
	return true
end

return M
