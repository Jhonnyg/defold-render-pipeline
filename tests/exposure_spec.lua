local M = {}

local function check_defaults()
	local pipeline = require("drp.internal.pipeline")
	local project = { ["drp.exposure_enabled"] = "1", ["drp.exposure_min_ev"] = "-6",
		["drp.exposure_center_weight"] = "0.75", ["drp.exposure_brighten_time"] = "bad" }
	_G.sys = { get_config_string = function(key, fallback) return project[key] or fallback end }
	for _, mode in ipairs({ "1", "0" }) do
		project["drp.clustered_resources"] = mode
		assert(pipeline.initialize({ quality = "low" }))
		local function active() return pipeline.get_active_profile().settings.exposure end
		assert(active().enabled and active().min_ev == -6 and active().center_weight == 0.75)
		assert(active().brighten_time == 1 and not pipeline.set_feature_property("exposure.min_ev", 0 / 0))
		assert(pipeline.set_feature_property("exposure.min_ev", -30))
		assert(active().min_ev == -6 and pipeline.begin_frame(0, 960, 540))
		assert(active().min_ev == -16)
		assert(pipeline.clear_runtime_overrides("exposure.min_ev"))
		assert(pipeline.begin_frame(0, 960, 540) and active().min_ev == -6)
		pipeline.finalize()
	end
end

function M.run()
	local saved, names = {}, { "render", "graphics", "vmath", "drp_native", "sys", "hash" }
	for _, name in ipairs(names) do saved[name] = _G[name] end
	check_defaults()
	_G.sys = nil
	_G.hash = function(value) return value end
	_G.graphics = setmetatable({}, { __index = function(_, key) return key end })
	_G.vmath = {
		vector4 = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end,
		matrix4 = function() return {} end,
	}
	local targets, textures = {}, {}
	local attempts, allocated, deleted = 0, 0, 0
	local active, width, height, failed_path, fail_at, previous
	local submitted, draws, source, adapted, history, weights, center
	local stages = { "drp_exposure_meter", "drp_exposure_reduce", "drp_exposure_reduce", "drp_exposure_adapt" }
	local sizes = { 64, 16, 4, 1 }
	_G.drp_native = {
		submit_fullscreen = function(path)
			assert(#draws == 0 and not submitted[path])
			if path == failed_path then return nil, "submission failure" end
			submitted[path] = true
			return true
		end,
	}
	_G.render = setmetatable({
		RENDER_TARGET_DEFAULT = "window",
		predicate = function(tags) return tags[1] end,
		constant_buffer = function() return {} end,
		render_target = function(_, desc)
			attempts = attempts + 1
			if attempts == fail_at then error("allocation failure") end
			allocated = allocated + 1
			targets[allocated] = desc.BUFFER_TYPE_COLOR0_BIT
			return allocated
		end,
		delete_render_target = function(target)
			assert(targets[target] and target ~= active)
			targets[target], deleted = nil, deleted + 1
		end,
		set_render_target = function(target)
			assert(target == "window" or targets[target])
			active = target
		end,
		set_viewport = function(_, _, w, h) width, height = w, h end,
		enable_texture = function(sampler, target)
			assert((targets[target] or target == "resolved") and active ~= target, "dead input or feedback")
			textures[sampler] = target
		end,
		disable_texture = function(sampler) textures[sampler] = nil end,
		draw = function(predicate, options)
			local path = predicate:gsub("^drp_(%a+)_", "/drp/features/%1/") .. ".materialc"
			assert(submitted[path], "missing fullscreen entry for " .. path)
			local i = #draws + 1
			if active == "window" then
				assert(textures.texture0 == source)
				if predicate == "drp_exposure_composite" then
					assert(adapted and textures.exposure_state == adapted)
					assert(textures.bloom_color == (i == 5 and source or draws[i - 1].target))
					assert(options.constants.hdr_settings.x == -1, "preserve manual EV compensation")
				end
			elseif predicate:match("^drp_exposure_") then
				assert(predicate == stages[i] and width == sizes[i] and height == sizes[i])
				assert(targets[active].width == width and targets[active].height == height)
				assert(textures.exposure_source == (i == 1 and source or draws[i - 1].target))
				if i == 1 then
					center = options.constants.exposure_settings.x
				elseif i == 4 then
					assert(textures.exposure_previous == (history and previous or draws[3].target))
					adapted, weights = active, options.constants.exposure_settings
				end
			elseif i == 5 and adapted then
				assert(predicate == "drp_bloom_down" and textures.bloom_source == source)
			end
			draws[i] = { name = predicate, target = active }
		end,
	}, { __index = function() return function() end end })

	local features = require("drp.internal.features")
	local resources = require("drp.internal.resources")
	local hdr = require("drp.features.hdr.hdr")
	local exposure = require("drp.features.exposure.exposure")
	local bloom = require("drp.features.bloom.bloom")
	resources.reset()
	assert(features.configure({ hdr, exposure, bloom }))
	local settings = features.apply_defaults({ rendering = { hdr = true, hdr_exposure = -1 } })
	local limits = { max_samplers_per_stage = 3, max_textures_per_stage = 3 }
	local context = {
		frame = 0, dt = 0.125, camera = { component = "main" }, profile = { settings = settings },
		capabilities = { features = { float_render_targets = true }, limits = limits },
		viewport = { width = 961, height = 541 },
	}
	features.initialize(context)

	-- nil skips metering, false seeds the new camera, true adapts from the previous frame.
	local function frame(use_history, resolved)
		context.frame = context.frame + 1
		submitted, draws, adapted, weights, history = {}, {}, nil, nil, use_history
		if context.transition then features.on_profile_changed(context, context.transition) end
		features.begin_frame(context)
		assert(not features.get_debug_source(context, "exposure.meter"))
		assert(not features.get_debug_source(context, "exposure.history"))
		if context.camera then
			local pass = { target = "window", rendered = false }
			features.configure_scene(context, pass)
			render.set_render_target(pass.target)
			features.resolve_scene(context, pass)
			assert(#draws == 0)
			pass.rendered, pass.resolved_color = true, resolved
			source = resolved or pass.target
			features.resolve_scene(context, pass)
			features.resolve_scene(context, pass)
			features.render_after_scene(context, pass)
			features.render_after_scene(context, pass)
			assert(not next(textures) and active == "window")
		end
		local info = exposure.get_diagnostics()
		local meter = features.get_debug_source(context, "exposure.meter")
		local current = features.get_debug_source(context, "exposure.history")
		local glow = bloom.get_diagnostics()
		local draws_before_presentation = (glow.available and glow.passes or 0) + (use_history ~= nil and 4 or 0)
		if context.camera and hdr.get_diagnostics().available then
			assert(#draws == draws_before_presentation + 1)
			local expected = use_history ~= nil and "drp_exposure_composite"
				or glow.available and "drp_bloom_composite" or "drp_hdr_tonemap"
			assert(draws[#draws].name == expected)
		else
			assert(#draws == 0)
		end
		if use_history == nil then
			assert(not info.available and not meter and not current and not adapted)
			assert(info.target_bytes == 0 and info.passes == 0)
		else
			assert(info.available and info.history_valid == use_history and info.passes == 4)
			assert(info.target_bytes == (64 * 64 + 16 * 16 + 4 * 4 + 2) * 8)
			assert(meter.target == draws[1].target and meter.width == 64 and meter.height == 64)
			assert(current.target == adapted and current.width == 1 and current.height == 1)
			local function rate(seconds)
				if not use_history or seconds == 0 then return 1 end
				return 1 - 2 ^ (-context.dt / seconds)
			end
			assert(center == info.center_weight and weights.x == info.min_ev and weights.y == info.max_ev)
			assert(math.abs(weights.z - rate(info.brighten_time)) < 1e-6)
			assert(math.abs(weights.w - rate(info.darken_time)) < 1e-6)
		end
		previous = adapted
		return info
	end

	assert(not frame().enabled and allocated == 1)
	local auto = settings.exposure
	auto.enabled = true
	local info = frame(false, "resolved")
	assert(info.min_ev == -4 and info.max_ev == 4 and info.center_weight == 0.5)
	assert(info.brighten_time == 1 and info.darken_time == 0.25)
	local first, before = previous, allocated
	frame(true)
	assert(previous ~= first)
	auto.brighten_time, auto.darken_time = 0, 0
	frame(true)
	assert(previous == first and allocated == before)
	auto.brighten_time, auto.darken_time = 1, 0.25
	context.dt = 0
	frame(true)
	assert(weights.z == 0 and weights.w == 0)
	-- A cut still seeds the target when the simulation is paused.
	features.on_message(context, hash("drp_reset_exposure"))
	frame(false)
	assert(weights.z == 1 and weights.w == 1)
	context.dt = 1 / 60
	auto.min_ev, auto.max_ev, auto.center_weight = 3, -2, math.huge
	info = frame(true)
	assert(info.min_ev == 3 and info.max_ev == 3 and info.center_weight == 0.5)
	auto.min_ev, auto.max_ev = -4, 4
	context.transition = {}
	auto.center_weight = 0.25
	settings.bloom.enabled = true
	frame(true, "resolved")
	assert(bloom.get_diagnostics().available)
	context.transition = nil
	context.viewport.width = 1200
	features.resize(context, context.viewport.width, context.viewport.height)
	frame(true)
	context.camera.component = "other"
	frame(false)
	context.frame = context.frame + 1
	frame(false)
	context.camera = nil
	frame()
	context.camera = { component = "other" }
	frame(false)
	limits.max_samplers_per_stage = 2
	assert(frame().reason and bloom.get_diagnostics().available)
	limits.max_samplers_per_stage = 3
	frame(false)
	failed_path = "/drp/features/exposure/adapt.materialc"
	assert(frame().reason and bloom.get_diagnostics().available)
	failed_path = nil
	frame(false)
	settings.rendering.hdr = false
	frame()
	assert(not next(targets))
	settings.rendering.hdr, settings.bloom.enabled = true, false
	-- Fail the second history allocation after HDR, the three meter levels and the first history.
	fail_at = attempts + 6
	assert(frame().reason and allocated - deleted == 1)
	before = attempts
	assert(frame().reason and attempts == before)
	fail_at, context.transition = nil, {}
	frame(false)
	context.transition = nil
	auto.enabled = false
	frame()
	assert(allocated - deleted == 1)
	auto.enabled = true
	frame(false)
	features.finalize(context)
	assert(not next(targets) and allocated == deleted)
	resources.reset()
	for _, name in ipairs(names) do _G[name] = saved[name] end
	return true
end

return M
