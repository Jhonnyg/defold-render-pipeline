local M = {}

-- A translation-only camera is enough to check projection offsets, motion
-- transforms and camera cuts without depending on Defold's vmath runtime.
local translation = {}
local function matrix(x, y, z)
	return setmetatable({ m00 = 1, m11 = 1, m22 = 1, m33 = 1,
		m03 = x or 0, m13 = y or 0, m23 = z or 0, m32 = 0 }, translation)
end
function translation.__mul(a, b)
	return matrix(a.m03 + b.m03, a.m13 + b.m13, a.m23 + b.m23)
end

local function check_project_defaults()
	local pipeline = require("drp.internal.pipeline")
	local previous_sys = _G.sys
	local project = { ["drp.aa_method"] = "SMAA", ["drp.aa_quality"] = "Ultra" }
	_G.sys = { get_config_string = function(key, fallback) return project[key] or fallback end }
	local function check(method, quality)
		local aa = pipeline.get_active_profile().settings.antialiasing
		assert(aa.method == method and aa.quality == quality)
	end
	assert(pipeline.initialize({ quality = "low" }))
	check("smaa", "ultra")
	assert(not pipeline.set_feature_property("aa.quality", "low"))
	assert(pipeline.set_feature_property("aa.method", "off"))
	assert(pipeline.set_feature_property("aa.quality", "high"))
	check("smaa", "ultra") -- Queue both changes until the next frame.
	assert(pipeline.begin_frame(0, 960, 640))
	check("off", "high")
	assert(pipeline.clear_runtime_overrides("antialiasing"))
	assert(pipeline.begin_frame(0, 960, 640))
	check("smaa", "ultra")
	pipeline.finalize()

	project["drp.aa_method"] = "TAA"
	project["drp.aa_motion_vectors"] = "0"
	assert(pipeline.initialize({ quality = "medium" }))
	check("taa", "ultra")
	assert(pipeline.get_active_profile().settings.antialiasing.motion_vectors == false)
	assert(pipeline.set_feature_property("aa.motion_vectors", true))
	assert(pipeline.begin_frame(0, 960, 640))
	assert(pipeline.get_active_profile().settings.antialiasing.motion_vectors)
	pipeline.finalize()

	project["drp.clustered_resources"] = "0"
	project["drp.aa_method"], project["drp.aa_quality"] = "unknown", "unknown"
	assert(pipeline.initialize({ quality = "low" }))
	check("off", "high")
	pipeline.finalize()
	_G.sys = previous_sys
end

function M.run()
	check_project_defaults()
	local saved, names = {}, { "render", "graphics", "vmath", "drp_native", "zlib" }
	for _, name in ipairs(names) do saved[name] = _G[name] end
	_G.graphics = setmetatable({}, { __index = function(_, key) return key end })
	_G.vmath = {
		vector4 = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end,
		matrix4 = matrix,
		inv = function(m) return matrix(-m.m03, -m.m13, -m.m23) end,
	}
	local targets, textures, draws, submissions = {}, {}, {}, {}
	local active, lookup, fail_target, fail_material, constants
	local allocations, uploads = 0, 0
	local temporal, resolved, previous, projection
	local motion_view, material
	_G.render = setmetatable({
		RENDER_TARGET_DEFAULT = "window",
		TEXTURE_BIT = 1,
		predicate = function(tags) return tags[1] end,
		constant_buffer = function() return {} end,
		render_target = function(name, desc)
			allocations = allocations + 1
			assert(not targets[name])
			if name == fail_target then error("out of memory") end
			targets[name] = desc
			return name
		end,
		delete_render_target = function(name)
			assert(targets[name] and active ~= name)
			targets[name] = nil
		end,
		set_render_target = function(name)
			assert(name == "window" or targets[name])
			active = name
		end,
		enable_texture = function(sampler, texture, attachment)
			assert(texture and texture ~= active and (targets[texture] or texture == lookup))
			if sampler == "taa_depth" then
				assert(attachment == graphics.BUFFER_TYPE_DEPTH_BIT)
				assert(targets[texture][attachment].flags == render.TEXTURE_BIT)
			end
			textures[sampler] = texture
		end,
		disable_texture = function(sampler)
			assert(textures[sampler])
			textures[sampler] = nil
		end,
		enable_material = function(name) material = name end,
		disable_material = function() material = nil end,
		draw = function(predicate, options)
			if active == "drp_taa_motion" then
				local surfaces = { model = "motion", drp_cluster_opaque = "motion", drp_cluster_moving = "motion",
					drp_cluster_mask = "motion_mask", drp_gi_receiver_skinned = "motion_skinned" }
				assert(material == "drp_taa_" .. surfaces[predicate])
				assert(options.constants.motion_projection.m03 == 0 and not resolved)
				motion_view = options.constants.motion_previous_view
				draws[#draws + 1] = predicate
				return
			end
			assert(submissions[predicate], "fullscreen entry missing")
			if predicate == "drp_hdr_tonemap" then
				assert(textures.texture0 == (resolved or "drp_hdr_scene"))
			elseif predicate == "drp_taa_resolve" or predicate == "drp_taa_resolve_motion" then
				if predicate == "drp_taa_resolve_motion" then
					assert(textures.taa_motion == "drp_taa_motion")
					assert(table.concat(draws, ",") == "model,drp_cluster_opaque,drp_cluster_moving,drp_cluster_mask,drp_gi_receiver_skinned")
				else
					assert(not textures.taa_motion and not motion_view)
				end
				assert(textures.taa_color == textures.taa_depth)
				assert(targets[active].BUFFER_TYPE_COLOR0_BIT.format == graphics.TEXTURE_FORMAT_RGBA16F)
				assert(not resolved)
				temporal, resolved, previous = options.constants, active, textures.taa_history
			elseif predicate == "drp_taa_present" then
				assert(active == "window" and textures.taa_color == "drp_taa_scene")
				assert(resolved and textures.taa_history == resolved)
			elseif predicate == "drp_smaa_edges" then
				constants = options.constants.aa_settings
				assert(textures.aa_color == "drp_smaa_color" and active == "drp_smaa_edges")
			elseif predicate == "drp_smaa_weights" then
				assert(textures.aa_edges == "drp_smaa_edges" and textures.aa_lookup == lookup)
				assert(active == "drp_smaa_weights")
			else
				assert(predicate == "drp_smaa_blend" and active == "window")
				assert(textures.aa_color == "drp_smaa_color" and textures.aa_weights == "drp_smaa_weights")
			end
			draws[#draws + 1] = active
		end,
	}, { __index = function() return function() end end })
	_G.zlib = { inflate = function(packed)
		assert(packed:byte(1) == 0x78)
		return string.rep("\0", 160 * 80 * 4)
	end }
	local function upload(w, h, bytes)
		assert(not lookup and w == 160 and h == 80 and #bytes == 4 * w * h)
		lookup, uploads = 42, uploads + 1
		return lookup
	end
	_G.drp_native = {
		submit_fullscreen = function(path)
			local key = path:match("/([%w_]+)%.materialc$")
			if key == fail_material then return nil, "render list full" end
			local prefix = key == "tonemap" and "drp_hdr_"
				or (key == "resolve" or key == "resolve_motion" or key == "present") and "drp_taa_" or "drp_smaa_"
			submissions[prefix .. key] = true
			return true
		end,
		delete_lookup_texture = function(id)
			assert(lookup and lookup == id)
			lookup = nil
		end,
	}
	local aa = require("drp.features.aa.aa")
	local hdr = require("drp.features.hdr.hdr")
	local resources = require("drp.internal.resources")
	resources.reset()
	local features = require("drp.internal.features")
	assert(features.configure({ aa, hdr }))
	features.initialize({})
	local settings = { rendering = {}, lighting = {} }
	local context = {
		frame = 0, profile = { settings = settings }, camera = {}, debug = {},
		capabilities = { features = { float_render_targets = true }, limits = {} },
		viewport = { width = 960, height = 640 },
	}
	local function frame()
		context.frame = context.frame + 1
		submissions, draws = {}, {}
		temporal, resolved, previous = nil, nil, nil
		motion_view = nil
		features.begin_frame(context)
		local pass = { target = "window", linear_output = false }
		features.configure_scene(context, pass)
		projection = pass.projection
		render.set_render_target(pass.target)
		features.resolve_scene(context, pass)
		aa.render_after_scene(context, pass)
		assert(#draws == 0 and not aa.get_debug_source(context, "aa.edges"))
		assert(not aa.get_debug_source(context, "aa.motion"))
		assert(not aa.get_debug_source(context, "aa.motion_dilated"))
		pass.rendered = true
		if pass.linear_output then
			aa.render_after_scene(context, pass)
			assert(#draws == 0, "HDR must finish first")
		end
		features.resolve_scene(context, pass)
		features.resolve_scene(context, pass)
		features.render_after_scene(context, pass)
		aa.render_after_scene(context, pass)
		assert(not next(textures) and active == "window")
		return aa.get_diagnostics()
	end
	assert(not frame().available and not next(submissions) and allocations == 0)
	settings.antialiasing = { method = "smaa" }
	local missing = frame()
	assert(missing.enabled and not missing.available and missing.method == "off")
	assert(missing.reason:match("rebuild") and allocations == 0)
	drp_native.create_lookup_texture = upload
	local decoder = _G.zlib
	_G.zlib = nil
	assert(frame().reason:match("zlib") and not next(submissions))
	_G.zlib = decoder
	fail_material = "weights"
	assert(frame().reason:match("render list full") and allocations == 0)
	fail_material = nil
	local sequence = "drp_smaa_edges,drp_smaa_weights,window"
	local ldr = frame()
	assert(ldr.available and table.concat(draws, ",") == sequence)
	assert(ldr.method == "smaa" and ldr.target_bytes == 960 * 640 * 16)
	assert(ldr.lookup_bytes == 51200 and ldr.debug_note:match("960x640"))
	assert(constants.z == 0.1 and constants.w == 16)
	assert(targets.drp_smaa_color.BUFFER_TYPE_DEPTH_BIT)
	assert(targets.drp_smaa_edges.BUFFER_TYPE_COLOR0_BIT.min_filter == graphics.TEXTURE_FILTER_LINEAR)
	assert(aa.get_debug_source(context, "aa.edges").target == "drp_smaa_edges")
	assert(aa.get_debug_source(context, "aa.weights").target == "drp_smaa_weights")
	settings.antialiasing.quality = "ultra"
	assert(frame().quality == "ultra" and allocations == 3)
	assert(constants.z == 0.05 and constants.w == 32)
	settings.rendering.hdr = true
	local linear = frame()
	assert(linear.available and table.concat(draws, ",") == "drp_smaa_color," .. sequence)
	assert(linear.target_bytes == 960 * 640 * 12)
	assert(not targets.drp_smaa_color.BUFFER_TYPE_DEPTH_BIT and uploads == 1)
	-- Another feature can own the display output. Leave it intact for either path.
	for _, linear_output in ipairs({ false, true }) do
		context.frame = context.frame + 1
		aa.begin_frame(context)
		local custom = { linear_output = linear_output, target = "custom" }
		if linear_output then custom.display_target = "custom_display" end
		aa.configure_scene(context, custom)
		assert(custom.target == "custom" and custom.display_target == (linear_output and "custom_display" or nil))
		assert(aa.get_diagnostics().reason == "custom scene output")
	end
	context.viewport.width = 800
	assert(frame().width == 800 and constants.x == 1 / 800 and uploads == 1)
	context.camera = nil
	assert(not frame().available and not aa.get_debug_source(context, "aa.weights"))
	context.camera = {}
	context.debug.bypass_post = true
	assert(not frame().available and not next(targets) and not next(submissions))
	context.debug.bypass_post = false
	context.capabilities.limits.max_textures_per_stage = 1
	assert(not frame().available and table.concat(draws) == "window")
	context.capabilities.limits.max_textures_per_stage = 2
	context.capabilities.limits.max_samplers_per_stage = 1
	assert(frame().reason:match("device limits") and table.concat(draws) == "window")
	context.capabilities.limits.max_samplers_per_stage = 2
	fail_target = "drp_smaa_weights"
	assert(frame().reason:match("out of memory") and table.concat(draws) == "window")
	assert(not targets.drp_smaa_color and not targets.drp_smaa_edges)
	local before = allocations
	assert(not frame().available and allocations == before, "avoid retrying failed allocation every frame")
	fail_target = nil
	context.viewport.height = 600
	assert(frame().available and constants.y == 1 / 600)
	settings.antialiasing.method = "off"
	local off = frame()
	assert(not off.available and not off.enabled and not targets.drp_smaa_color and table.concat(draws) == "window")
	assert(off.target_bytes == 0 and off.lookup_bytes == 51200 and not off.debug_note)
	settings.antialiasing.method = "smaa"
	assert(frame().available and uploads == 1)

	-- Low sampler limits must choose SMAA without jitter or reallocating every frame.
	context.camera = { component = "main", view = matrix(), projection = matrix(), near = 0.1, far = 100 }
	settings.antialiasing = { method = "taa", quality = "high" }
	local fallback = frame()
	assert(fallback.method == "smaa" and fallback.fallback_reason:match("three") and not projection)
	before = allocations
	assert(frame().method == "smaa" and allocations == before)
	context.capabilities.limits = {}
	context.capabilities.features.sampleable_depth = false
	assert(frame().fallback_reason:match("depth") and not projection)
	context.capabilities.features.sampleable_depth = true

	-- Seed the first LDR resolve, then ping-pong without sampling the write attachment.
	settings.rendering.hdr = false
	local start = frame()
	assert(start.method == "taa" and start.history_samples == 1 and start.target_bytes == 800 * 600 * 24)
	assert(previous == "drp_taa_scene" and temporal.taa_settings.x == 0)
	assert(temporal.taa_settings.w == 0 and not aa.get_debug_source(context, "aa.motion_dilated"))
	assert(#draws == 2 and draws[2] == "window" and not aa.get_debug_source(context, "aa.edges"))
	local sum_x, sum_y, last = projection.m03, projection.m13, resolved
	for sample = 2, 8 do
		assert(frame().history_samples == sample and previous == last and resolved ~= last)
		last = resolved
		sum_x, sum_y = sum_x + projection.m03, sum_y + projection.m13
		assert(math.abs(projection.m03) <= 1 / 800 and math.abs(projection.m13) <= 1 / 600)
	end
	assert(math.abs(sum_x) + math.abs(sum_y) < 1e-10)
	assert(context.camera.projection.m03 == 0 and context.camera.projection.m13 == 0)
	context.camera.view = matrix(0.1)
	assert(frame().history_samples == 8 and temporal.taa_reprojection.m03 == -0.1)
	context.camera.view = matrix(5)
	assert(frame().history_samples == 1 and temporal.taa_settings.x == 0)
	assert(frame().history_samples == 2)
	require("drp.drp").reset_aa_history()
	assert(frame().history_samples == 1)
	context.camera.component = "other"
	assert(frame().history_samples == 1)
	context.frame = context.frame + 1
	assert(frame().history_samples == 1)
	context.viewport.width = 900
	assert(frame().history_samples == 1)
	settings.antialiasing.quality = "ultra"
	assert(frame().history_samples == 1)
	assert(temporal.taa_settings.w == 1)

	-- HDR tone maps the resolved image once. No separate LDR target is retained.
	settings.rendering.hdr = true
	local hdr_taa = frame()
	assert(hdr_taa.history_samples == 1 and hdr_taa.target_bytes == 900 * 600 * 16)
	assert(not targets.drp_taa_scene and previous == "drp_hdr_scene" and #draws == 2)
	assert(frame().history_samples == 2)
	-- Older engines and three-sampler devices retain camera-only TAA.
	assert(aa.get_diagnostics().motion_reason:match("model history"))
	context.capabilities.features.model_history = true
	context.capabilities.limits.max_samplers_per_stage = 3
	before = allocations
	assert(frame().motion_reason:match("four") and not targets.drp_taa_motion)
	assert(before == allocations, "camera-only TAA must not allocate a motion target")
	context.capabilities.limits.max_samplers_per_stage = 4
	local first = frame()
	assert(first.motion_vectors and first.history_samples == 1 and first.target_bytes == 900 * 600 * 28)
	local raw = aa.get_debug_source(context, "aa.motion")
	local dilated = aa.get_debug_source(context, "aa.motion_dilated")
	assert(raw.target == "drp_taa_motion" and raw.mode == "motion" and not raw.depth_target)
	assert(dilated.mode == "motion_dilated" and dilated.target == raw.target)
	assert(dilated.depth_target == "drp_hdr_scene" and dilated.ultra)
	local old_view = context.camera.view
	context.camera.view = matrix(5.1)
	assert(frame().history_samples == 2 and motion_view == old_view)
	settings.rendering.hdr = false
	assert(frame().target_bytes == 900 * 600 * 36 and draws[7] == "window")
	before = allocations
	settings.antialiasing.quality = "high"
	assert(frame().history_samples == 1 and allocations == before and #draws == 7)
	dilated = aa.get_debug_source(context, "aa.motion_dilated")
	assert(dilated.depth_target == "drp_taa_scene" and not dilated.ultra and temporal.taa_settings.w == 0)
	context.viewport.width = 920
	assert(frame().history_samples == 1 and targets.drp_taa_motion.BUFFER_TYPE_DEPTH_BIT.width == 920)
	settings.antialiasing.motion_vectors = false
	assert(frame().motion_reason:match("profile") and not targets.drp_taa_motion)
	local unavailable, reason = aa.get_debug_source(context, "aa.motion_dilated")
	assert(not unavailable and reason:match("profile"))
	settings.antialiasing.motion_vectors = true
	fail_target = "drp_taa_motion"
	assert(frame().motion_reason:match("allocation") and not targets.drp_taa_motion)
	before = allocations
	assert(frame().method == "taa" and allocations == before)
	fail_target = nil
	context.transition = {}
	fail_material = "resolve_motion"
	assert(frame().motion_reason:match("resolve") and not targets.drp_taa_motion)
	context.transition = nil
	assert(frame().history_samples == 2 and not motion_view)
	fail_material = nil
	settings.rendering.hdr = true
	assert(frame().motion_vectors)
	context.capabilities.features.model_history = false
	fail_material = "resolve"
	assert(frame().method == "smaa" and not projection and not targets.drp_taa_history_a)
	fail_material = nil
	fail_target = "drp_taa_history_b"
	assert(frame().method == "smaa" and not targets.drp_taa_history_a and not projection)
	before = allocations
	assert(frame().method == "smaa" and allocations == before)
	fail_target = nil
	context.transition = {}
	assert(frame().history_samples == 1)
	context.transition = nil
	context.debug.bypass_post = true
	assert(not frame().available and not projection and not next(targets))
	context.debug.bypass_post = false
	assert(frame().history_samples == 1)
	settings.antialiasing.method = "off"
	assert(not frame().available and not targets.drp_taa_history_a and not projection)
	features.finalize({})
	assert(aa.get_diagnostics().lookup_bytes == 0)
	assert(not lookup and not next(targets))
	resources.reset()

	-- Two unrelated effects share one velocity buffer even with AA excluded.
	local samples = 0
	local function consumer(name)
		return { name = name, build = function(g)
			g:pass({ name = name, stage = "resolve_scene", reads = { "scene.motion" },
				execute = function(_, _, outputs)
					assert(outputs["scene.motion"] == "drp_taa_motion")
					samples = samples + 1
				end })
		end }
	end
	assert(features.configure({ consumer("first"), consumer("second") }))
	context.capabilities.features.model_history = true
	features.initialize(context)
	context.frame, draws, resolved = context.frame + 1, {}, nil
	before = allocations
	features.begin_frame(context)
	features.resolve_scene(context, { rendered = true, target = "window" })
	assert(allocations == before + 1 and #draws == 5 and samples == 2)
	features.finalize(context)
	assert(not next(targets))
	resources.reset()
	for _, name in ipairs(names) do _G[name] = saved[name] end
	return true
end

return M
