local M = {}

local function check_groups()
	local controls = require("drp.internal.debug_controls")
	local groups = {}
	for _, control in ipairs(controls.get_descriptors()) do
		if control.feature == "grading" then groups[control.id] = control.group or false end
	end
	for _, key in ipairs({ "enabled", "strength", "lut_strength" }) do
		assert(groups["grading." .. key] == false, "shared grading control must stay visible")
	end
	for _, key in ipairs({ "temperature", "tint", "contrast", "saturation" }) do
		assert(groups["grading." .. key] == "Basic")
	end
	for band, group in pairs({ filter = "Filter", shadows = "Low", midtones = "Mid", highlights = "High" }) do
		for _, channel in ipairs({ "r", "g", "b" }) do
			assert(groups["grading." .. band .. "_" .. channel] == group)
		end
	end
	local properties = require("drp.internal.properties")
	for _, invalid in ipairs({ false, "  " }) do
		local _, err = properties.new({ { feature = "test", key = "test", id = "test.test", path = "test.test",
			type = "boolean", default = false, ui = { label = "Test", group = invalid } } })
		assert(err and err:find("ui.group", 1, true))
	end
end

local function check_defaults()
	local pipeline = require("drp.internal.pipeline")
	local project = { ["drp.grading_enabled"] = "1", ["drp.grading_temperature"] = "-0.25",
		["drp.grading_contrast"] = "bad", ["drp.grading_saturation"] = "1.25" }
	_G.sys = { get_config_string = function(key, fallback) return project[key] or fallback end }
	for _, mode in ipairs({ "1", "0" }) do
		project["drp.clustered_resources"] = mode
		assert(pipeline.initialize({ quality = "low" }))
		check_groups()
		local function active() return pipeline.get_active_profile().settings.grading end
		assert(active().enabled and active().temperature == -0.25)
		assert(active().contrast == 1 and active().saturation == 1.25)
		assert(not pipeline.set_feature_property("grading.temperature", 0 / 0))
		assert(pipeline.set_feature_property("grading.temperature", 3))
		assert(active().temperature == -0.25 and pipeline.begin_frame(0, 960, 540))
		assert(active().temperature == 1)
		assert(pipeline.clear_runtime_overrides("grading.temperature"))
		assert(pipeline.begin_frame(0, 960, 540) and active().temperature == -0.25)
		pipeline.finalize()
	end
end

function M.run()
	local saved, names = {}, { "render", "graphics", "vmath", "drp_native", "sys", "hash", "resource", "msg" }
	for _, name in ipairs(names) do saved[name] = _G[name] end
	check_defaults()
	_G.sys = nil
	_G.hash = function(value) return value end
	_G.graphics = setmetatable({}, { __index = function(_, key) return key end })
	_G.vmath = {
		vector4 = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end,
		matrix4 = function() return {} end,
	}
	local path = "/test/grade.texturec"
	local copy = require("drp.internal.utils").copy
	local lut = { width = 256, height = 16, type = graphics.TEXTURE_TYPE_2D, handle = 1001, mipmaps = 1 }
	_G.resource = { get_texture_info = function(request)
		if request ~= path then error("texture is not loaded") end
		return copy(lut) -- a cached info table cannot see a reload's new handle
	end }

	local targets, textures = {}, {}
	local allocations, live = 0, 0
	local active, submitted, draws, presentation, pass, expected_lut, fail_submission, parameters
	local material = "/drp/features/grading/composite.materialc"
	_G.drp_native = {
		submit_fullscreen = function(name)
			assert(draws == 0 and not submitted[name])
			if fail_submission and name == material then return nil, "submission failure" end
			submitted[name] = true
			return true
		end,
	}
	_G.render = setmetatable({
		RENDER_TARGET_DEFAULT = "window",
		predicate = function(tags) return tags[1] end,
		constant_buffer = function() return {} end,
		render_target = function()
			allocations, live = allocations + 1, live + 1
			targets[allocations] = true
			return allocations
		end,
		delete_render_target = function(target)
			assert(targets[target] and target ~= active)
			targets[target], live = nil, live - 1
		end,
		set_render_target = function(target)
			assert(target == "window" or targets[target])
			active = target
		end,
		enable_texture = function(sampler, target, attachment)
			assert(active ~= target and target ~= nil)
			if sampler == "grading_lut" and expected_lut then
				assert(target == expected_lut and not attachment, "LUTs bind directly by texture handle")
			else
				assert(targets[target] or target == "resolved")
			end
			textures[sampler] = target
		end,
		disable_texture = function(sampler) textures[sampler] = nil end,
		draw = function(predicate, options)
			local name = predicate:gsub("^drp_(%a+)_", "/drp/features/%1/") .. ".materialc"
			assert(submitted[name], "missing fullscreen entry for " .. name)
			draws = draws + 1
			if active ~= "window" then return end
			assert(not presentation, "tone map exactly once")
			presentation = predicate
			local scene = pass.resolved_color or pass.target
			assert(textures.texture0 == scene)
			if predicate == "drp_grading_composite" then
				assert(textures.grading_lut == (expected_lut or scene))
				assert(textures.bloom_color == (pass.bloom and pass.bloom.target or scene))
				assert(textures.exposure_state == (pass.exposure and pass.exposure.target or scene))
				parameters = options.constants
				assert(parameters.hdr_settings.x == -1, "keep EV compensation")
				assert(parameters.grading_balance.w == (pass.exposure and 1 or 0))
			end
		end,
	}, { __index = function() return function() end end })

	local features = require("drp.internal.features")
	local resources = require("drp.internal.resources")
	local hdr = require("drp.features.hdr.hdr")
	local exposure = require("drp.features.exposure.exposure")
	local bloom = require("drp.features.bloom.bloom")
	local grading = require("drp.features.grading.grading")
	resources.reset()
	assert(features.configure({ hdr, exposure, bloom, grading }))
	local settings = features.apply_defaults({ rendering = { hdr = true, hdr_exposure = -1 } })
	local limits = { max_samplers_per_stage = 4, max_textures_per_stage = 4 }
	local context = {
		frame = 0, dt = 1 / 60, camera = { component = "main" }, profile = { settings = settings },
		capabilities = { features = { float_render_targets = true }, limits = limits },
		viewport = { width = 960, height = 540 },
	}
	features.initialize(context)

	local plain, graded = "drp_hdr_tonemap", "drp_grading_composite"
	local function frame(expected, handle)
		context.frame = context.frame + 1
		submitted, draws, presentation, expected_lut = {}, 0, nil, handle
		features.begin_frame(context)
		pass = { target = "window", rendered = false }
		features.configure_scene(context, pass)
		render.set_render_target(pass.target)
		features.resolve_scene(context, pass)
		assert(draws == 0)
		pass.rendered = true
		if pass.linear_output and context.frame % 2 == 0 then pass.resolved_color = "resolved" end
		features.resolve_scene(context, pass)
		features.render_after_scene(context, pass)
		features.render_after_scene(context, pass)
		assert(presentation == expected and not next(textures))
		local info = grading.get_diagnostics()
		assert(info.available == (expected == graded))
		assert(info.passes == 0 and info.target_bytes == 0)
		if expected == graded then
			local uniforms = parameters.grading_settings
			assert(uniforms.x == info.strength and uniforms.y == info.contrast and uniforms.z == info.saturation)
			assert(uniforms.w == (handle and info.lut_strength or 0), "invalid or absent LUT must have zero contribution")
		end
		local glow, auto = bloom.get_diagnostics(), exposure.get_diagnostics()
		assert(draws == (expected and 1 or 0) + glow.passes + auto.passes, "grading is a fused pass")
		assert(live == (expected and 1 or 0) + glow.passes + (auto.available and 5 or 0))
		return info
	end

	local grade = settings.grading
	assert(not frame(plain).enabled and not submitted[material])
	grade.enabled = true
	assert(frame(plain).enabled and not submitted[material], "neutral grading must bypass the shader")
	for _, key in ipairs({ "temperature", "tint" }) do
		for _, sign in ipairs({ -1, 1 }) do
			grade[key] = sign
			frame(graded)
			local balance = parameters.grading_balance
			if key == "temperature" then
				assert(sign * (balance.x - balance.z) > 0, "positive temperature warms neutral gray")
			else
				assert(balance.x == balance.z and sign * (balance.x - balance.y) > 0, "positive tint favors magenta")
			end
			assert(math.abs(0.2126 * balance.x + 0.7152 * balance.y + 0.0722 * balance.z - 1) < 1e-6)
		end
		grade[key] = 0
	end
	grade.filter_r, grade.filter_g, grade.filter_b = 0.25, 1.5, 0.75
	frame(graded)
	local filter = parameters.grading_balance
	assert(filter.x == 0.25 and filter.y == 1.5 and filter.z == 0.75)
	grade.filter_r, grade.filter_g, grade.filter_b = 1, 1, 1
	for _, key in ipairs({ "contrast", "saturation", "shadows_g", "midtones_b", "highlights_r" }) do
		grade[key] = 0.8
		frame(graded)
		grade[key] = 1
	end
	grade.contrast, grade.tint, grade.highlights_r = 0 / 0, math.huge, 3
	local safe = frame(graded)
	assert(safe.contrast == 1 and safe.tint == 0 and parameters.grading_highlights.x == 2)
	grade.contrast, grade.tint, grade.highlights_r = 1, 0, 1
	grade.temperature, grade.strength = 0.5, 0
	frame(plain)
	grade.temperature, grade.strength, grade.lut = 0, 1, path
	assert(frame(graded, lut.handle).lut_size == 16)
	assert(parameters.grading_shadows.w == 0, "LUT-only pass must skip linear grading")
	lut.handle = 1002
	grade.lut_strength = 0.6
	frame(graded, lut.handle)
	grade.lut_strength = 0
	frame(plain)
	grade.lut_strength, lut.width = 1, 255
	assert(frame(plain).lut_reason)
	grade.saturation = 0.7
	assert(frame(graded).lut_size == 0, "invalid LUT must not drop other adjustments")
	assert(parameters.grading_shadows.w == 1)
	lut.width, lut.type = 256, graphics.TEXTURE_TYPE_CUBE_MAP
	assert(frame(graded).lut_reason)
	lut.type = graphics.TEXTURE_TYPE_2D
	grade.lut = "/missing.texturec"
	assert(frame(graded).lut_reason)
	local drp = require("drp.drp")
	_G.msg = { post = function(receiver, id, message)
		assert(receiver == "@render:" and id == "drp_set_color_lut")
		features.on_message(context, hash(id), message)
	end }
	drp.set_color_lut(path)
	assert(frame(graded, lut.handle).lut_size == 16)
	lut.handle = nil
	assert(frame(graded).lut_reason, "unloaded LUT must not use a stale handle")
	lut.handle = 1003
	frame(graded, lut.handle)
	drp.set_color_lut(nil)
	assert(frame(graded).lut_reason, "clearing the runtime override restores the configured LUT")
	grade.lut = nil
	assert(frame(graded).lut_size == 0)
	assert(allocations == 1, "adjustments and LUT changes must reuse the HDR target")

	settings.bloom.enabled = true
	frame(graded)
	settings.exposure.enabled = true
	grade.lut = path
	frame(graded, lut.handle)
	assert(pass.bloom and pass.exposure)
	limits.max_samplers_per_stage = 3
	assert(frame("drp_exposure_composite").reason)
	limits.max_samplers_per_stage, limits.max_textures_per_stage = 4, 3
	frame("drp_exposure_composite")
	limits.max_textures_per_stage = 4
	fail_submission = true
	assert(frame("drp_exposure_composite").reason)
	settings.exposure.enabled = false
	frame("drp_bloom_composite")
	fail_submission = false
	settings.exposure.enabled, settings.bloom.enabled = true, false
	frame(graded, lut.handle)
	settings.rendering.hdr = false
	assert(frame(nil).reason and not next(targets))
	features.finalize(context)
	resources.reset()
	for _, name in ipairs(names) do _G[name] = saved[name] end
	return true
end

return M
