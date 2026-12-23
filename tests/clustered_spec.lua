local M = {}

function M.run()
	local saved = {}
	for _, name in ipairs({ "sys", "graphics", "vmath", "render", "camera", "drp_native", "hash" }) do
		saved[name] = rawget(_G, name)
	end
	local width, height = 960, 640
	local camera_near = 0.1
	local build_resources = "1"
	local gi_path, launch_view, draw_gui, volume_path, volume_models, renderer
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
			if name == "drp.draw_gui" then return draw_gui or default end
			if name == "bootstrap.render" then return renderer or default end
			if name == "drp.gi_path" then return gi_path or default end
			if name == "drp.gi_volume_path" then return volume_path or default end
			if name == "drp.gi_volume_models" then return volume_models or default end
			return name == "drp.clustered_resources" and build_resources or default
		end,
		get_config_number = function(_, default) return default end,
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
		inv = function(value) return value end,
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
				volume = options.constants.gi_volume_options,
				actors = selected_compute == "drp_gi_actors" and options.constants or nil,
				gains = selected_compute == "drp_gi_gather" and options.constants.gi_gains or nil }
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
	local gi_settings, gi_motion, shadow_scale, lookup
	local hints, binding_tag = true, 0
	local ui_draws = {}
	reader.load = function(path)
		assert(path == "/gallery.giz")
		local data = { buffers = {}, n = 40000, groups = 129, rows = 32, binding_tag = binding_tag, edge_hints = hints, shadow_scale = 1/256, bytes = 64 }
		for i = 6, 9 do data.buffers[i] = drp_native.create_storage_buffer(16) end
		return data
	end
	render.render_target = function(name, attachments)
		assert(not targets[name] and attachments[graphics.BUFFER_TYPE_DEPTH_BIT])
		if fail_spot and name == "drp_gi_spot" then return nil end
		targets[name] = attachments[graphics.BUFFER_TYPE_COLOR0_BIT].width
		return name
	end
	render.delete_render_target = function(name) assert(targets[name]); targets[name] = nil end
	render.set_projection = function(p)
		if p.m00 == 1/256 then shadow_scale = p.m00 end
	end
	local shadow_draws, material = {}, nil
	render.enable_material = function(name)
		materials[name] = true
		material = name
	end
	render.draw = function(predicate, options)
		if options and options.constants and options.constants.gi_shadow_mode then
			shadow_draws[#shadow_draws + 1] = { predicate, material, options.constants }
			return
		end
		if predicate == "gui" or predicate == "drp_debug_overlay" then ui_draws[#ui_draws + 1] = predicate end
		if options and options.constants then
			lookup = options.constants.gi_lookup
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
	assert(materials.drp_gi_model and materials.drp_gi_opaque and materials.drp_gi_mask)
	-- Inspect both queued passes after submission to catch reused mutable constants.
	assert(#shadow_draws == 8)
	for i, predicate in ipairs({ "drp_cluster_opaque", "model", "drp_cluster_mask", "drp_gi_receiver_skinned" }) do
		local sun, spot = shadow_draws[i], shadow_draws[i+4]
		assert(sun[1] == predicate and spot[1] == predicate and sun[2] == spot[2])
		assert(sun[3].gi_shadow_mode.x == 0 and spot[3].gi_shadow_mode.x == 1)
	end
	assert(shadow_draws[1][2] == "drp_gi_depth_opaque" and shadow_draws[2][2] == "drp_gi_depth_opaque")
	assert(shadow_draws[3][2] == "drp_gi_depth_mask" and shadow_draws[4][2] == "drp_gi_depth_skinned")
	assert(gi_settings.x == 1 and gi_settings.z == 1 and gi_settings.w == 1)
	local last = #calls
	assert(calls[last - 3].name == "drp_gi_sources" and calls[last - 3].x == 313)
	assert(calls[last - 2].name == "drp_gi_groups" and calls[last - 2].x == 3)
	local gather = calls[last - 1]
	assert(gather.name == "drp_gi_gather" and gather.x == 32768 and gather.y == 2)
	assert(gather.gains.x == 0 and gather.gains.y == 2 and gather.gains.z == 0.25)
	assert(calls[last].name == "drp_gi_filter" and gi_motion.x == 0)
	assert(materials.drp_gi_receiver_skinned)

	-- Default materials and GUI behavior stay unchanged until requested.
	assert(lookup.z == 0 and not materials.drp_gi_adaptive_model)
	assert(ui_draws[#ui_draws] == "drp_debug_overlay" and not table.concat(ui_draws):find("gui"))
	assert(not pipeline.get_feature_diagnostics("gi").adaptive)
	pipeline.on_message("drp_debug_command", {command="set", view="gi.receivers"})
	pipeline.on_message("drp_debug_command", {command="set_control", id="gi.adaptive", value=true})
	materials = {}
	frame()
	assert(gi_settings.y == 3 and gi_settings.w == 0 and lookup.z == 1)
	assert(materials.drp_gi_adaptive_opaque and materials.drp_gi_adaptive_mask and materials.drp_gi_adaptive_model)
	assert(materials.drp_gi_receiver_skinned and not materials.drp_gi_model)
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
	assert(lookup.z == 0 and materials.drp_gi_opaque)
	assert(pipeline.set_runtime_overrides({lighting={gi_surface=false, gi_edge_limit=1}}))
	frame()
	assert(lookup.z == 0 and gi_settings.z == 0)
	pipeline.on_message("drp_debug_command", {command="reset"})
	pipeline.on_message("drp_debug_command", {command="reset_control", id="gi.adaptive"})
	assert(pipeline.set_feature_property("gi.surface", true))
	frame()
	assert(gi_settings.y == 0 and gi_settings.w == 1 and lookup.z == 0)

	-- Each proxy gathers six directions before the patch filter reuses its inputs.
	local function submit(actors, count, waiting)
		pipeline.on_message("gi_proxies", { actors = actors, waiting = waiting })
		frame()
		assert(pipeline.get_feature_diagnostics("gi").proxies == count and gi_motion.x == count)
		local i = #calls
		assert(calls[i].name == "drp_gi_filter")
		if count == 0 then
			assert(calls[i-1].name == "drp_gi_gather")
			return
		end
		assert(calls[i-4].name == "drp_gi_groups")
		assert(calls[i-3].name == "drp_gi_gather" and calls[i-3].gains.w == count)
		assert(calls[i-2].name == "drp_gi_compact" and calls[i-2].x == 313)
		local gather = calls[i-1]
		assert(gather.name == "drp_gi_actors" and gather.x == count and gather.y == 6)
		return gather.actors
	end
	local ball = { sphere = vmath.vector4(2, 1, 0, 0.5), albedo = vmath.vector4(1, 0, 0, 1), owner = 42 }
	local limb = { sphere = ball.sphere, albedo = ball.albedo, owner = 7, skinned = true, reach = 2, weight = 0.5 }
	pipeline.on_message("gi_lighting", { reflect = false })
	local pose = submit({ball}, 1)
	assert(gi_motion.y == 0 and gi_motion.z == 1)
	assert(pose.gi_poses[2].w == 42 and pose.gi_support[1].z == 1 and ball.albedo.w == 1)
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
	assert(pipeline.get_feature_diagnostics("gi").waiting == 0)
	pipeline.on_message("gi_lighting", {})
	assert(pipeline.set_runtime_overrides({ lighting = { gi_enabled = false } }))
	materials = {}
	frame()
	assert(gi_settings.x == 0 and gi_settings.w == 0)
	assert(calls[#calls].name == "drp_gi_gather" and calls[#calls].gains.y == 1)
	assert(materials.drp_gi_depth_opaque and materials.drp_gi_depth_mask and materials.drp_gi_opaque)
	assert(pipeline.set_quality("low"))
	materials = {}
	frame()
	assert(#calls == 0 and not materials.drp_gi_opaque and not materials.drp_gi_depth_mask)
	pipeline.finalize()
	assert(not next(targets) and count_buffers() == 0)
	-- Prebound UVs and older DGI4 bakes must never select adaptive shaders.
	hints, draw_gui = false, "1"
	for _, tag in ipairs({0, 42}) do
		binding_tag, launch_view = tag, "gi.receivers"
		ui_draws, materials = {}, {}
		start()
		assert(pipeline.set_feature_property("gi.adaptive", true))
		frame()
		assert(gi_settings.y == 3 and materials.drp_gi_model and lookup.x == tag and lookup.z == 0)
		assert(not pipeline.get_feature_diagnostics("gi").adaptive)
		assert(table.concat(ui_draws, ",") == "gui,drp_debug_overlay")
		pipeline.on_message("drp_debug_command", {command="reset"})
		frame()
		assert(gi_settings.y == 0, "launch view must only apply once")
		pipeline.finalize()
	end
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
	assert(not surface.volume_sites and calls[#calls].name == "drp_gi_gather")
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
			assert(gather.name == "drp_gi_gather" and gather.volume.x == mode)
			assert(gather.volume.y == (directional and 1 or 0))
			assert(gather.gains.x == .5 and gather.gains.y == 2 and gather.gains.z == 3)
			assert(calls[i-3].name == (directional and "drp_gi_volume_sources" or "drp_gi_sources"))
		end
		check(3)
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
