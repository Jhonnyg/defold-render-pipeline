local M = {}

local function check_defaults()
	local pipeline = require("drp.internal.pipeline")
	local project = { ["drp.bloom_enabled"] = "1", ["drp.bloom_quality"] = "LOW",
		["drp.bloom_intensity"] = "0.37", ["drp.bloom_threshold"] = "bad", ["drp.bloom_radius"] = "3" }
	_G.sys = { get_config_string = function(key, fallback) return project[key] or fallback end }
	for _, clustered in ipairs({ "1", "0" }) do
		project["drp.clustered_resources"] = clustered
		assert(pipeline.initialize({ quality = "low" }))
		local function active() return pipeline.get_active_profile().settings.bloom end
		assert(active().enabled and active().quality == "low" and active().intensity == 0.37)
		assert(active().threshold == 1 and active().radius == 1)
		assert(not pipeline.set_feature_property("bloom.quality", "bad"))
		assert(pipeline.set_feature_property("bloom.intensity", 0.5))
		assert(active().intensity == 0.37)
		assert(pipeline.begin_frame(0, 960, 540))
		assert(active().intensity == 0.5)
		assert(pipeline.clear_runtime_overrides("bloom.intensity"))
		assert(pipeline.begin_frame(0, 960, 540))
		assert(active().intensity == 0.37)
		pipeline.finalize()
	end
end

-- Exercise the real frame hooks with a renderer that tracks which textures
-- were written this frame. Reading the previous frame's pool contents is a bug.
function M.run()
	local saved, names = {}, { "render", "graphics", "vmath", "drp_native", "sys" }
	for _, name in ipairs(names) do saved[name] = _G[name] end
	check_defaults()
	_G.sys = nil
	_G.graphics = setmetatable({}, { __index = function(_, key) return key end })
	_G.vmath = {
		vector4 = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end,
		matrix4 = function() return {} end,
	}
	local targets, textures = {}, {}
	local attempts, deleted, allocated = 0, 0, 0
	local active, width, height, fail_at, fail_material
	local submitted, draws, written, source, presentation
	local function bound(target)
		for _, input in pairs(textures) do
			if input == target then return true end
		end
		return false
	end
	_G.drp_native = {
		submit_fullscreen = function(path)
			assert(#draws == 0 and not submitted[path])
			if path == fail_material then return nil, "submission failure" end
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
			assert(targets[target] and target ~= active and not bound(target))
			targets[target], deleted = nil, deleted + 1
		end,
		set_render_target = function(target)
			assert(target == "window" or targets[target])
			active = target
		end,
		set_viewport = function(_, _, w, h) width, height = w, h end,
		enable_texture = function(sampler, target)
			assert(target ~= active and written[target], "feedback or stale input")
			textures[sampler] = target
		end,
		disable_texture = function(sampler) textures[sampler] = nil end,
		draw = function(predicate, options)
			local path = predicate:gsub("^drp_(%a+)_", "/drp/features/%1/") .. ".materialc"
			assert(submitted[path], "missing fullscreen entry for " .. path)
			assert(not bound(active) and next(textures))
			if active == "window" then
				presentation = options.constants.hdr_settings
				assert(textures.texture0 == source, "presentation must use the resolved scene")
				if predicate == "drp_bloom_composite" then assert(textures.bloom_color == draws[#draws].target) end
			else
				local color = targets[active]
				assert(color.width == width and color.height == height and color.format == "TEXTURE_FORMAT_RGBA16F")
				assert(textures.bloom_source == (#draws == 0 and source or draws[#draws].target))
				if predicate == "drp_bloom_up" then
					local detail = targets[textures.bloom_detail]
					assert(detail and detail.width == width and detail.height == height)
				end
			end
			written[active] = true
			draws[#draws + 1] = { name = predicate, target = active, width = width, height = height }
		end,
	}, { __index = function() return function() end end })

	local features = require("drp.internal.features")
	local resources = require("drp.internal.resources")
	local hdr = require("drp.features.hdr.hdr")
	local bloom = require("drp.features.bloom.bloom")
	resources.reset()
	assert(features.configure({ hdr, bloom }))
	local settings = features.apply_defaults({ rendering = { hdr = true } })
	local limits = { max_samplers_per_stage = 2, max_textures_per_stage = 2 }
	local context = {
		frame = 0, camera = {}, profile = { settings = settings },
		capabilities = { features = { float_render_targets = true }, limits = limits },
		viewport = { width = 961, height = 541 },
	}
	features.initialize(context)
	local function frame(levels, resolved)
		context.frame = context.frame + 1
		submitted, draws, written, presentation = {}, {}, {}, nil
		features.begin_frame(context)
		assert(not features.get_debug_source(context, "bloom.result"))
		if context.camera then
			local pass = { target = "window", linear_output = false, rendered = false }
			features.configure_scene(context, pass)
			render.set_render_target(pass.target)
			features.resolve_scene(context, pass)
			assert(#draws == 0)
			pass.rendered, pass.resolved_color = true, resolved
			source = resolved or pass.target
			written[source] = true
			features.resolve_scene(context, pass)
			features.resolve_scene(context, pass)
			features.render_after_scene(context, pass)
			features.render_after_scene(context, pass)
			assert(not next(textures) and active == "window")
		end
		local info = bloom.get_diagnostics()
		local first = features.get_debug_source(context, "bloom.prefilter")
		local result = features.get_debug_source(context, "bloom.result")
		if not levels then
			assert(not info.available and not first and not result and info.target_bytes == 0)
			if context.camera and hdr.get_diagnostics().available then
				assert(#draws == 1 and draws[1].name == "drp_hdr_tonemap")
			else
				assert(#draws == 0)
			end
			return info
		end
		assert(info.available and info.levels == levels and #draws == 2 * levels)
		assert(first.target == draws[1].target and result.target == draws[#draws - 1].target)
		assert(draws[#draws].name == "drp_bloom_composite")
		local bytes = 0
		for i = 1, #draws - 1 do
			local level = math.min(i, 2 * levels - i)
			local divisor = 2 ^ level * (settings.bloom.quality == "low" and 2 or 1)
			local draw = draws[i]
			assert(draw.name == (i <= levels and "drp_bloom_down" or "drp_bloom_up"))
			assert(draw.width == math.ceil(context.viewport.width / divisor))
			assert(draw.height == math.ceil(context.viewport.height / divisor))
			bytes = bytes + draw.width * draw.height * 8
		end
		assert(bytes == info.target_bytes)
		return info
	end

	assert(not frame().enabled and allocated == 1)
	local defaults = settings.bloom
	settings.bloom = true
	assert(not frame().enabled)
	settings.bloom = defaults
	settings.bloom.enabled, settings.bloom.intensity = true, 0
	assert(frame().enabled and allocated == 1 and not submitted["/drp/features/bloom/down.materialc"])
	-- Raw runtime overrides bypass interactive slider validation.
	settings.bloom.intensity, settings.bloom.quality = 0 / 0, "invalid"
	settings.bloom.threshold, settings.bloom.soft_knee = math.huge, -1
	settings.bloom.radius, settings.bloom.tint_r = 3, "bad"
	local clamped = frame(6)
	assert(clamped.intensity == 0.15 and clamped.quality == "high" and clamped.threshold == 1)
	assert(clamped.radius == 1 and clamped.soft_knee == 0 and clamped.tint_r == 1)
	local before = allocated
	settings.rendering.hdr_exposure = -1
	settings.bloom = { enabled = true, quality = "high", intensity = 0.4, threshold = 2,
		tint_r = 0.5, tint_g = 1, tint_b = 2 }
	frame(6, "resolved")
	assert(presentation.x == -1 and presentation.y == 0.2 and presentation.z == 0.4 and presentation.w == 0.8)
	assert(allocated == before, "stable frames reuse targets")
	settings.bloom.quality = "low"
	frame(4)
	assert(allocated == before and allocated - deleted == 8, "reuse overlapping sizes and trim extras")
	context.camera = nil
	frame()
	context.camera = {}
	settings.rendering.hdr = false
	frame()
	settings.rendering.hdr = true
	fail_material = "/drp/features/hdr/tonemap.materialc"
	frame()
	fail_material = nil
	limits.max_samplers_per_stage = 1
	frame()
	limits.max_samplers_per_stage = 2
	fail_material = "/drp/features/bloom/composite.materialc"
	assert(frame().reason)
	fail_material = nil
	context.transition = {}
	frame(4)
	context.transition = nil
	context.viewport = { width = 801, height = 603 }
	fail_at = attempts + 4
	assert(frame().reason)
	assert(allocated - deleted == 1, "partial pyramid must be cancelled before rendering")
	before, fail_at = attempts, nil
	frame()
	assert(attempts == before, "do not retry a failed pyramid every frame")
	context.viewport.width = 805
	frame(4)
	context.viewport = { width = 3, height = 2 }
	settings.bloom.quality = "high"
	frame(2)
	context.viewport = { width = 1, height = 1 }
	frame(1)
	settings.bloom.enabled = false
	frame()
	assert(allocated - deleted == 1, "disabled bloom should leave only the HDR scene")
	features.finalize(context)
	assert(not next(targets) and allocated == deleted)
	resources.reset()
	for _, name in ipairs(names) do _G[name] = saved[name] end
	return true
end

return M
