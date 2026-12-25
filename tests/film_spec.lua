local M = {}

local function check_controls()
	local pipeline = require("drp.internal.pipeline")
	local controls = require("drp.internal.debug_controls")
	local project = { ["drp.film_vignette_enabled"] = "1", ["drp.film_center_x"] = "0.375",
		["drp.film_grain_size"] = "2", ["drp.film_grain_animated"] = "0", ["drp.film_dither_strength"] = "bad" }
	_G.sys = { get_config_string = function(key, fallback) return project[key] or fallback end }
	for _, mode in ipairs({ "1", "0" }) do
		project["drp.clustered_resources"] = mode
		assert(pipeline.initialize({ quality = "low" }))
		local function active() return pipeline.get_active_profile().settings.film end
		assert(active().vignette_enabled and active().center_x == 0.375 and active().grain_size == 2)
		assert(not active().grain_animated and active().dither_strength == 1)
		local groups = {}
		for _, control in ipairs(controls.get_descriptors()) do
			if control.feature == "film" then groups[control.id] = control.group end
		end
		assert(groups["film.vignette_radius"] == "Vignette" and groups["film.center_y"] == "Vignette")
		assert(groups["film.grain_size"] == "Grain" and groups["film.dither_strength"] == "Dither")
		assert(not pipeline.set_feature_property("film.grain_size", 0 / 0))
		assert(pipeline.set_feature_property("film.grain_size", 9))
		assert(active().grain_size == 2 and pipeline.begin_frame(0, 960, 540))
		assert(active().grain_size == 4)
		assert(pipeline.clear_runtime_overrides("film.grain_size"))
		assert(pipeline.begin_frame(0, 960, 540) and active().grain_size == 2)
		pipeline.finalize()
	end
end

function M.run()
	local saved, names = {}, { "render", "graphics", "vmath", "drp_native", "sys", "hash" }
	for _, name in ipairs(names) do saved[name] = _G[name] end
	check_controls()
	_G.sys = nil
	_G.hash = function(value) return value end
	_G.graphics = setmetatable({}, { __index = function(_, key) return key end })
	_G.vmath = {
		vector4 = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end,
		matrix4 = function() return {} end,
	}
	local targets, textures, allocated, live = {}, {}, 0, 0
	local active, entries, submissions, draws, presentation, constants, pass
	local samplers = { drp_hdr_tonemap = 1, drp_bloom_composite = 2,
		drp_exposure_composite = 3, drp_grading_composite = 4 }
	_G.drp_native = {
		submit_fullscreen = function(path)
			assert(draws == 0 and not entries[path])
			entries[path], submissions = true, submissions + 1
			return true
		end,
	}
	_G.render = setmetatable({
		RENDER_TARGET_DEFAULT = "window",
		predicate = function(tags) return tags[1] end,
		constant_buffer = function() return {} end,
		render_target = function()
			allocated, live = allocated + 1, live + 1
			targets[allocated] = true
			return allocated
		end,
		delete_render_target = function(target)
			assert(targets[target] and target ~= active)
			targets[target], live = nil, live - 1
		end,
		set_render_target = function(target)
			assert(target == "window" or targets[target])
			active = target
		end,
		enable_texture = function(sampler, target)
			assert(active ~= target and (targets[target] or target == "resolved"))
			textures[sampler] = target
		end,
		disable_texture = function(sampler) textures[sampler] = nil end,
		draw = function(predicate, options)
			local path = predicate:gsub("^drp_(%a+)_", "/drp/features/%1/") .. ".materialc"
			assert(entries[path], "missing fullscreen entry for " .. path)
			draws = draws + 1
			if active ~= "window" then return end
			assert(not presentation and textures.texture0 == (pass.resolved_color or pass.target))
			presentation, constants = predicate, options.constants
			local count = 0
			for _ in pairs(textures) do count = count + 1 end
			assert(count == samplers[predicate], "film must reuse existing samplers")
			assert(constants.hdr_settings.x == -1)
		end,
	}, { __index = function() return function() end end })

	local features = require("drp.internal.features")
	local resources = require("drp.internal.resources")
	local hdr = require("drp.features.hdr.hdr")
	local exposure = require("drp.features.exposure.exposure")
	local bloom = require("drp.features.bloom.bloom")
	local grading = require("drp.features.grading.grading")
	local film = require("drp.features.film.film")
	resources.reset()
	-- Film runs after the other effects and writes into whichever presentation they selected.
	assert(features.configure({ hdr, exposure, bloom, grading, film }))
	local settings = features.apply_defaults({ rendering = { hdr = true, hdr_exposure = -1 } })
	local limits = { max_samplers_per_stage = 1, max_textures_per_stage = 1 }
	local context = {
		frame = 0, dt = 1 / 60, camera = { component = "main" }, profile = { settings = settings },
		capabilities = { features = { float_render_targets = true }, limits = limits },
		viewport = { width = 960, height = 540 },
	}
	features.initialize(context)

	local plain, graded = "drp_hdr_tonemap", "drp_grading_composite"
	local function frame(expected, enabled)
		context.frame = context.frame + 1
		entries, submissions, draws, presentation, constants, pass = {}, 0, 0, nil, nil, nil
		features.begin_frame(context)
		if context.camera then
			pass = { target = "window", rendered = false }
			features.configure_scene(context, pass)
			render.set_render_target(pass.target)
			features.resolve_scene(context, pass)
			assert(not pass.film and draws == 0)
			pass.rendered = true
			if pass.linear_output and context.frame % 2 == 0 then pass.resolved_color = "resolved" end
			features.resolve_scene(context, pass)
			features.resolve_scene(context, pass)
			features.render_after_scene(context, pass)
			features.render_after_scene(context, pass)
			assert((pass.film ~= nil) == enabled)
		end
		assert(presentation == expected and not next(textures))
		local info = film.get_diagnostics()
		assert(info.available == enabled and info.passes == 0 and info.target_bytes == 0)
		local glow, auto = bloom.get_diagnostics(), exposure.get_diagnostics()
		local base = hdr.get_diagnostics().available and 1 or 0
		assert(draws == (expected and 1 or 0) + glow.passes + auto.passes)
		assert(live == base + glow.passes + (auto.available and 5 or 0))
		assert(submissions == base + (glow.available and 3 or 0) + (auto.available and 4 or 0)
			+ (grading.get_diagnostics().available and 1 or 0))
		if constants then
			assert(constants.film_vignette.x == (info.vignette_enabled and info.vignette_intensity or 0))
			assert(constants.film_noise.x == (info.grain_enabled and info.grain_intensity or 0))
			assert(constants.film_noise.w == (info.dither_enabled and info.dither_strength or 0))
			if info.vignette_enabled and info.vignette_intensity > 0 then
				local scale = constants.film_center
				local aspect = context.viewport.width / context.viewport.height
				assert(math.abs(scale.z / scale.w - aspect ^ info.vignette_roundness) < 1e-6)
				assert(math.abs(scale.z ^ 2 + scale.w ^ 2 - 4) < 1e-6)
			end
		end
		return info
	end

	local f = settings.film
	assert(not frame(plain, false).enabled)
	f.vignette_enabled = true
	local info = frame(plain, true)
	assert(info.enabled and info.vignette_intensity == 0.4 and info.vignette_roundness == 0)
	assert(constants.film_vignette.y == 0.3 and constants.film_vignette.z == 1)
	assert(constants.film_center.x == 0.5 and constants.film_center.y == 0.5)
	f.center_x, f.center_y, f.vignette_radius, f.vignette_softness = -1, 0.7, 1, 0 / 0
	f.vignette_intensity, f.vignette_roundness = 3, 1
	info = frame(plain, true)
	assert(info.vignette_intensity == 1 and constants.film_vignette.y == 0.99 and constants.film_vignette.z == 1)
	assert(constants.film_center.x == 0 and constants.film_center.y == 0.7)
	f.vignette_enabled, f.grain_enabled = false, true
	context.dt = 1 / 24
	frame(plain, true)
	assert(constants.film_noise.x == 0.2 and constants.film_noise.y == 1 and constants.film_vignette.w == 1)
	local seed = constants.film_noise.z
	frame(plain, true)
	assert(seed + 1 == constants.film_noise.z, "grain advances once per 1/24 second")
	seed, context.dt = constants.film_noise.z, 1 / 120
	for _ = 1, 2 do
		frame(plain, true)
		assert(seed == constants.film_noise.z, "grain should hold between film frames")
	end
	context.dt = 0
	frame(plain, true)
	assert(seed == constants.film_noise.z, "paused grain must hold still")
	context.camera, context.dt = nil, 1 / 24
	assert(frame(nil, false).reason)
	context.camera, context.dt = { component = "main" }, 0
	frame(plain, true)
	assert(seed == constants.film_noise.z, "missing scene must not advance grain")
	context.dt, f.grain_animated, f.grain_size, f.grain_response = 1 / 60, false, 0, -1
	frame(plain, true)
	seed = constants.film_noise.z
	frame(plain, true)
	assert(seed == 0 and constants.film_noise.z == 0 and constants.film_noise.y == 1 and constants.film_vignette.w == 0)
	f.grain_enabled, f.dither_enabled, f.dither_strength = false, true, 0.75
	frame(plain, true)
	assert(constants.film_noise.w == 0.75 and allocated == 1)
	f.dither_strength = 0
	assert(frame(plain, false).enabled)

	f.vignette_enabled, f.grain_enabled, f.dither_strength = true, true, 1
	limits.max_samplers_per_stage, limits.max_textures_per_stage = 4, 4
	settings.bloom.enabled = true
	frame("drp_bloom_composite", true)
	settings.exposure.enabled = true
	frame("drp_exposure_composite", true)
	settings.grading.enabled, settings.grading.saturation = true, 0.8
	frame(graded, true)
	assert(pass.bloom and pass.exposure and pass.grading)
	local before = allocated
	f.vignette_enabled, f.grain_enabled, f.dither_enabled = false, false, false
	assert(not frame(graded, false).enabled and allocated == before)
	settings.grading.enabled, settings.exposure.enabled, settings.bloom.enabled = false, false, false
	frame(plain, false)
	f.vignette_enabled = true
	context.debug = { bypass_post = true }
	assert(frame(nil, false).reason)
	context.debug = nil
	frame(plain, true)
	settings.rendering.hdr = false
	assert(frame(nil, false).reason and not next(targets))
	settings.rendering.hdr = true
	context.viewport = { width = 540, height = 960 }
	f.vignette_roundness = 0.5
	frame(plain, true)
	features.finalize(context)
	assert(not next(targets))
	resources.reset()
	for _, name in ipairs(names) do _G[name] = saved[name] end
	return true
end

return M
