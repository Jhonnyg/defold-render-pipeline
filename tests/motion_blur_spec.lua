local drp = require("drp.drp")
local resources = require("drp.internal.resources")
local features = require("drp.internal.features")
local blur = require("drp.features.motion_blur.motion_blur")
local hdr = require("drp.features.hdr.hdr")
local aa = require("drp.features.aa.aa")

-- Model translations and projection jitter separately from the active target.
local matrix = {}
local function transform(x, y)
	return setmetatable({ m00 = 1, m11 = 1, m22 = 1, m33 = 1, m32 = 0, m23 = 0,
		m03 = x or 0, m13 = y or 0 }, matrix)
end
function matrix.__mul(a, b) return transform(a.m03 + b.m03, a.m13 + b.m13) end

local function run()
	local saved, names = {}, { "render", "graphics", "vmath", "drp_native", "sys", "hash" }
	for _, name in ipairs(names) do saved[name] = _G[name] end
	local project = { ["drp.motion_blur_enabled"] = "1", ["drp.motion_blur_shutter_angle"] = "999",
		["drp.motion_blur_max_radius"] = "bad", ["drp.motion_blur_motion_vectors"] = "0" }
	_G.sys = { get_config_string = function(key, fallback) return project[key] or fallback end }
	for _, mode in ipairs({ "1", "0" }) do
		project["drp.clustered_resources"] = mode
		assert(drp.initialize({ quality = "low" }))
		local s = drp.get_active_profile().settings.motion_blur
		assert(s.enabled and s.shutter_angle == 360 and s.max_radius == 16 and not s.motion_vectors)
		assert(s.transparent and drp.set_feature_property("motion_blur.transparent", false))
		assert(not drp.set_feature_property("motion_blur.max_radius", 0 / 0))
		drp.finalize()
	end
	_G.sys = nil
	_G.hash = function(value) return value end
	_G.graphics = setmetatable({}, { __index = function(_, k) return k end })
	_G.vmath = {
		vector4 = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end,
		matrix4 = transform, inv = function(t) return transform(-t.m03, -t.m13) end,
	}
	local targets, bindings, allocations = {}, {}, 0
	local active, fail_target, fail_material, submitted, pass, draws, model_draws, taa_color, constants
	local material, transparent_draws, depth_write, depth_test
	local scene, motion = "drp_hdr_scene", "drp_taa_motion"
	_G.drp_native = {
		submit_fullscreen = function(path)
			assert(#draws == 0 and not submitted[path])
			if path == fail_material then return nil, "missing material" end
			submitted[path] = true
			return true
		end,
	}
	_G.render = setmetatable({
		RENDER_TARGET_DEFAULT = "window", TEXTURE_BIT = 1,
		predicate = function(tags) return tags[1] end,
		constant_buffer = function() return {} end,
		render_target = function(name, desc)
			allocations = allocations + 1
			if allocations == fail_target then error("out of memory") end
			assert(not targets[name])
			targets[name] = desc
			return name
		end,
		delete_render_target = function(name)
			assert(targets[name] and active ~= name and not next(bindings))
			targets[name] = nil
		end,
		set_render_target = function(name)
			assert(name == "window" or targets[name])
			active = name
		end,
		enable_texture = function(key, name, attachment)
			assert(targets[name] and name ~= active)
			if key == "blur_depth" or key == "taa_depth" then
				assert(name == scene and attachment == graphics.BUFFER_TYPE_DEPTH_BIT)
				assert(targets[name][attachment].flags == render.TEXTURE_BIT)
			end
			bindings[key] = name
		end,
		disable_texture = function(key) assert(bindings[key]) bindings[key] = nil end,
		enable_material = function(name) material = name end,
		disable_material = function() material = nil end,
		enable_state = function(state) if state == graphics.STATE_DEPTH_TEST then depth_test = true end end,
		disable_state = function(state) if state == graphics.STATE_DEPTH_TEST then depth_test = false end end,
		set_depth_mask = function(enabled) depth_write = enabled end,
		draw = function(predicate, options)
			if active == motion then
				assert(depth_test and depth_write)
				if predicate == "drp_cluster_transparent" then
					assert(material == "drp_taa_motion_transparent" and model_draws == 5)
					transparent_draws = transparent_draws + 1
				else
					model_draws = model_draws + 1
				end
				return
			end
			local stage = predicate:match("^drp_motion_blur_(.*)")
			if stage then
				assert(submitted["/drp/features/motion_blur/" .. stage .. ".materialc"])
				if stage ~= "neighbor" then
					constants = options.constants
					assert(bindings.blur_depth == scene)
					assert(bindings.blur_motion == (constants.blur_settings.z == 1 and motion or scene))
				end
				if stage == "neighbor" then assert(bindings.blur_tiles == draws[1]) end
				if stage == "gather" then
					assert(bindings.blur_neighbor == draws[2] and bindings.blur_color == (taa_color or scene))
				end
				draws[#draws + 1] = active
			elseif predicate == "drp_hdr_tonemap" then
				assert(active == "window" and bindings.texture0 == (draws[3] or taa_color or scene))
			else
				assert(predicate == "drp_taa_resolve_motion" and bindings.taa_motion == motion)
				taa_color = active
			end
		end,
	}, { __index = function() return function() end end })

	local controls = { enabled = true }
	local settings = { rendering = { hdr = true }, motion_blur = controls }
	local caps = { features = { float_render_targets = true, sampleable_depth = true }, limits = {} }
	local camera = { component = "main", view = transform(), projection = transform(), near = 0.1, far = 100 }
	local context = { frame = 0, dt = 1 / 60, camera = camera, capabilities = caps, profile = { settings = settings },
		viewport = { width = 961, height = 541 } }
	local function frame()
		context.frame = context.frame + 1
		submitted, draws, model_draws, transparent_draws, taa_color = {}, {}, 0, 0, nil
		features.begin_frame(context)
		pass = { target = "window" }
		features.configure_scene(context, pass)
		features.resolve_scene(context, pass)
		assert(not next(draws) and not pass.resolved_color)
		pass.rendered = true
		features.resolve_scene(context, pass)
		features.resolve_scene(context, pass)
		features.render_after_scene(context, pass)
		assert(not next(bindings) and active == "window")
		local info = blur.get_diagnostics()
		assert(info.passes == #draws and model_draws == ((info.motion_vectors or taa_color) and 5 or 0))
		local transparent = info.motion_vectors and controls.transparent ~= false
		assert(info.transparent == transparent and transparent_draws == (transparent and 1 or 0))
		return info
	end

	-- The camera path works with the AA module completely excluded.
	assert(features.configure({ blur, hdr }))
	features.initialize(context)
	assert(not frame().history_valid and not pass.resolved_color)
	camera.view = transform(0.125)
	local info = frame()
	assert(info.available and info.history_valid and info.passes == 3 and not info.motion_vectors)
	assert(info.target_bytes == 8 * (961 * 541 + 2 * 121 * 68))
	assert(info.motion_reason:match("model history") and not targets[motion])
	assert(constants.blur_reprojection.m03 == -0.125 and constants.blur_settings.x == 0.25)
	assert(constants.blur_viewport.z == 0 and constants.blur_settings.y == 16 * 541 / 1080)
	assert(blur.get_debug_source(context, "motion_blur.tiles").target == draws[1])
	assert(blur.get_debug_source(context, "motion_blur.result").target == pass.resolved_color)
	local before = allocations
	controls.shutter_angle = 90
	context.transition = { previous = { effective = "high" }, current = { effective = "high" } }
	assert(frame().history_valid and constants.blur_settings.x == 0.125 and allocations == before)
	context.transition = nil
	drp.reset_motion_blur()
	assert(not frame().history_valid and #draws == 0)
	assert(not blur.get_debug_source(context, "motion_blur.result"))
	assert(frame().history_valid)
	features.on_message(context, "drp_reset_motion_blur")
	assert(not frame().history_valid)
	camera.view = transform(5)
	assert(not frame().history_valid)
	camera.component = "other"
	assert(not frame().history_valid)
	context.viewport.width = 969
	assert(not frame().history_valid)
	context.dt = 0.3
	assert(not frame().history_valid)
	context.dt = 1 / 60
	assert(frame().history_valid)
	caps.features.model_history = true
	assert(frame().motion_vectors and #draws == 0)
	assert(frame().history_valid and constants.blur_settings.z == 1)
	controls.motion_vectors = false
	assert(not frame().motion_vectors and not targets[motion])
	controls.motion_vectors = true
	controls.max_radius = 0
	assert(not frame().available and not targets[motion] and not targets[scene].BUFFER_TYPE_DEPTH_BIT.flags)
	controls.max_radius = 16
	caps.limits.max_samplers_per_stage = 3
	assert(frame().reason:match("four") and not targets[motion])
	caps.limits = {}
	caps.features.sampleable_depth = false
	assert(frame().reason:match("depth") and not targets[motion])
	caps.features.sampleable_depth = true
	settings.rendering.hdr = false
	assert(frame().reason:match("HDR") and not next(targets))
	settings.rendering.hdr = true
	controls.motion_vectors = false
	fail_material = "/drp/features/motion_blur/gather.materialc"
	assert(frame().reason:match("submission") and not pass.resolved_color)
	fail_material, fail_target = nil, allocations + 2
	assert(frame().reason:match("allocation") and not pass.resolved_color)
	before = allocations
	assert(frame().reason:match("allocation") and allocations == before)
	controls.enabled = false
	assert(not frame().enabled and not pass.resolved_color)
	features.finalize(context)
	resources.reset()
	assert(not next(targets))

	-- Both effects read one model pass. Only the sharp TAA target feeds history.
	settings.antialiasing = { method = "taa", motion_vectors = true }
	controls.enabled, controls.motion_vectors = true, true
	assert(features.configure({ blur, aa, hdr }))
	features.initialize(context)
	assert(frame().motion_vectors and pass.resolved_color == taa_color)
	assert(frame().passes == 3 and model_draws == 5 and pass.resolved_color ~= taa_color)
	-- Blended coverage adds a predicate to the existing model pass. TAA
	-- alone must never request it, even after a frame that used it.
	before = allocations
	controls.transparent = false
	assert(not frame().transparent and transparent_draws == 0 and allocations == before)
	controls.transparent = true
	assert(frame().transparent and transparent_draws == 1 and allocations == before)
	assert(constants.blur_viewport.z == pass.jitter_x and constants.blur_viewport.w == pass.jitter_y)
	assert(pass.jitter_y ~= 0 and constants.blur_reprojection.m03 == 0)
	controls.motion_vectors = false
	assert(not frame().motion_vectors and targets[motion] and model_draws == 5)
	features.finalize(context)
	resources.reset()
	assert(not next(targets))
	for _, name in ipairs(names) do _G[name] = saved[name] end
	return true
end

return { run = run }
