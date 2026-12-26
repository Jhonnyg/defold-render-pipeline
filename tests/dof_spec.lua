local M = {}

local function check_controls()
	local pipeline = require("drp.internal.pipeline")
	local controls = require("drp.internal.debug_controls")
	local project = { ["drp.dof_enabled"] = "1", ["drp.dof_focus_distance"] = "8.5",
		["drp.dof_aperture"] = "bad", ["drp.dof_sensor_width"] = "100", ["drp.dof_foreground"] = "0" }
	_G.sys = { get_config_string = function(key, fallback) return project[key] or fallback end }
	for _, mode in ipairs({ "1", "0" }) do
		project["drp.clustered_resources"] = mode
		project["drp.dof_quality"] = mode == "1" and "LOW" or "unsupported"
		assert(pipeline.initialize({ quality = "low" }))
		local function active() return pipeline.get_active_profile().settings end
		local d = active().dof
		assert(active().post.dof and d.focus_distance == 8.5 and d.aperture == 2.8 and d.sensor_width == 70)
		assert(not d.foreground and d.background and d.max_blur_radius == 24)
		assert(d.quality == (mode == "1" and "low" or "high"))
		local paths = {}
		for _, control in ipairs(controls.get_descriptors()) do
			if control.feature == "dof" then paths[control.id] = control.path end
		end
		assert(paths["dof.enabled"] == "post.dof")
		for _, key in ipairs({ "quality", "focus_distance", "aperture", "sensor_width", "max_blur_radius", "foreground", "background" }) do
			assert(paths["dof." .. key] == "dof." .. key)
		end
		assert(not pipeline.set_feature_property("dof.quality", "medium"))
		assert(not pipeline.set_feature_property("dof.focus_distance", 0 / 0))
		assert(pipeline.set_feature_property("dof.focus_distance", 20000))
		assert(pipeline.set_feature_property("dof.enabled", false))
		assert(active().post.dof and active().dof.focus_distance == 8.5)
		assert(pipeline.begin_frame(0, 960, 540))
		assert(not active().post.dof and active().dof.focus_distance == 10000)
		assert(pipeline.clear_runtime_overrides("post.dof"))
		assert(pipeline.clear_runtime_overrides("dof.focus_distance"))
		assert(pipeline.begin_frame(0, 960, 540) and active().post.dof and active().dof.focus_distance == 8.5)
		pipeline.finalize()
	end
end

-- Compare the shader's depth coefficients to the thin-lens equation in mm.
local function check_lens(context, info, lens)
	local camera, viewport = context.camera, context.viewport
	local near, far, focus = camera.near, camera.far, info.focus_distance
	local focal = info.sensor_width * camera.projection.m00 / 2
	local diameter = focal / info.aperture
	assert(math.abs(info.focal_length - focal) < 1e-6)
	for _, distance in ipairs({ near, focus, far }) do
		local depth = far * (distance - near) / (distance * (far - near))
		local coc = diameter * focal / (1000 * focus - focal) * (1 - focus / distance)
		local pixels = coc * viewport.width / info.sensor_width / 2
		assert(math.abs(lens.x - (1 - depth) * lens.y - pixels) < 1e-6)
	end
	local radius = math.min(64, info.max_blur_radius * viewport.height / 1080)
	assert(lens.z == (info.foreground and -radius or 0))
	assert(lens.w == (info.background and radius or 0))
end

local function check_field(draws, input, direction, source, scene, coc, tiles, info)
	if info.quality == "low" then
		local vertical = draws[input]
		local horizontal = draws[vertical.inputs.dof_source]
		local prefilter = draws[horizontal.inputs.dof_source]
		assert(prefilter.name == "drp_dof_prefilter" and prefilter.constants.dof_field.x == direction)
		assert(prefilter.inputs.dof_source == source and prefilter.inputs.dof_depth == scene)
		for index, draw in ipairs({ horizontal, vertical }) do
			local field = draw.constants.dof_field
			assert(draw.name == "drp_dof_blur" and field.x == direction)
			assert(field.z == 2 - index and field.w == index - 1)
			assert(field.y * 2 + 1 == info.axis_taps)
			assert(draw.inputs.dof_coc == coc and draw.inputs.dof_tiles == tiles)
			assert(draw.width == prefilter.width and draw.height == prefilter.height)
		end
		return
	end
	local gather = draws[input]
	assert(gather.name == "drp_dof_gather" and gather.constants.dof_field.x == direction)
	local field = gather.constants.dof_field
	local taps = 1
	for ring = 1, field.y do taps = taps + 6 * ring end
	assert(field.y >= 5 and field.y <= 8 and field.z == taps, "normalize by every tap, including the center")
	assert(field.z == info.gather_taps and field.w == info.pyramid_levels - 1)
	local inputs = gather.inputs
	assert(inputs.dof_coc == coc and inputs.dof_tiles == tiles)
	local half, quarter, eighth = draws[inputs.dof_half], draws[inputs.dof_quarter], draws[inputs.dof_eighth]
	assert(half.name == "drp_dof_prefilter" and half.constants.dof_field.x == direction)
	assert(half.inputs.dof_source == source and half.inputs.dof_depth == scene)
	if info.pyramid_levels > 1 then
		assert(quarter.name == "drp_dof_down" and quarter.inputs.dof_source == half.target)
	else
		assert(quarter == half)
	end
	if info.pyramid_levels > 2 then
		assert(eighth.name == "drp_dof_down" and eighth.inputs.dof_source == quarter.target)
	else
		assert(eighth == quarter)
	end
	for _, dimension in ipairs({ "width", "height" }) do
		assert(half[dimension] == gather[dimension])
		assert(quarter == half or quarter[dimension] == math.ceil(half[dimension] / 2))
		assert(eighth == quarter or eighth[dimension] == math.ceil(quarter[dimension] / 2))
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
	local targets, textures = {}, {}
	local attempts, allocated, deleted = 0, 0, 0
	local active, width, height, fail_at, fail_material
	local submitted, draws, written, source, scene, pass
	_G.drp_native = {
		submit_fullscreen = function(path)
			assert(#draws == 0 and not submitted[path])
			if path == fail_material then return nil, "submission failure" end
			submitted[path] = true
			return true
		end,
	}
	_G.render = setmetatable({
		RENDER_TARGET_DEFAULT = "window", TEXTURE_BIT = 1,
		predicate = function(tags) return tags[1] end,
		constant_buffer = function() return {} end,
		render_target = function(_, desc)
			attempts = attempts + 1
			if attempts == fail_at then error("allocation failure") end
			allocated = allocated + 1
			targets[allocated] = desc
			return allocated
		end,
		delete_render_target = function(target)
			assert(targets[target] and target ~= active and not next(textures))
			targets[target], deleted = nil, deleted + 1
		end,
		set_render_target = function(target)
			assert(target == "window" or targets[target])
			active = target
		end,
		set_viewport = function(_, _, w, h) width, height = w, h end,
		enable_texture = function(sampler, target, attachment)
			assert(target ~= active and written[target], "feedback or stale input")
			if sampler == "dof_depth" then
				assert(target == scene and attachment == graphics.BUFFER_TYPE_DEPTH_BIT)
				assert(targets[scene].BUFFER_TYPE_DEPTH_BIT.flags == render.TEXTURE_BIT)
			else
				assert(attachment == graphics.BUFFER_TYPE_COLOR0_BIT)
			end
			textures[sampler] = target
		end,
		disable_texture = function(sampler) textures[sampler] = nil end,
		draw = function(predicate, options)
			local path = predicate:gsub("^drp_(%a+)_", "/drp/features/%1/") .. ".materialc"
			assert(submitted[path], "missing fullscreen entry for " .. path)
			assert(next(textures))
			if active == "window" then
				assert(textures.texture0 == (pass.resolved_color or pass.target))
			else
				local color = targets[active].BUFFER_TYPE_COLOR0_BIT
				assert(color.width == width and color.height == height and color.format == "TEXTURE_FORMAT_RGBA16F")
			end
			local inputs = {}
			for key, value in pairs(textures) do inputs[key] = value end
			written[active] = true
			draws[#draws + 1] = { name = predicate, target = active, width = width, height = height,
				inputs = inputs, constants = options.constants }
		end,
	}, { __index = function() return function() end end })

	local features = require("drp.internal.features")
	local resources = require("drp.internal.resources")
	local hdr = require("drp.features.hdr.hdr")
	local exposure = require("drp.features.exposure.exposure")
	local dof = require("drp.features.dof.dof")
	local bloom = require("drp.features.bloom.bloom")
	resources.reset()
	assert(features.configure({ bloom, dof, exposure, hdr }))
	local settings = features.apply_defaults({ rendering = { hdr = true } })
	local limits = { max_samplers_per_stage = 5, max_textures_per_stage = 5 }
	local support = { float_render_targets = true, sampleable_depth = true }
	local camera = { component = "main", near = 0.1, far = 100, projection = { m00 = 2, m32 = -1 } }
	local context = {
		frame = 0, dt = 1 / 60, camera = camera, profile = { settings = settings },
		capabilities = { features = support, limits = limits },
		viewport = { width = 961, height = 541 },
	}
	features.initialize(context)
	local views = { "dof.coc", "dof.tiles", "dof.near", "dof.far" }
	local function frame(expected, incoming)
		context.frame = context.frame + 1
		submitted, draws, written, pass = {}, {}, {}, nil
		features.begin_frame(context)
		for _, id in ipairs(views) do assert(not features.get_debug_source(context, id)) end
		if context.camera then
			pass = { target = "window", rendered = false }
			features.configure_scene(context, pass)
			scene = pass.target
			render.set_render_target(scene)
			features.resolve_scene(context, pass)
			features.resolve_scene(context, { rendered = true, target = "foreign" })
			assert(#draws == 0 and not pass.resolved_color)
			pass.rendered, pass.resolved_color = true, incoming
			source = incoming or scene
			written[scene], written[source] = true, true
			features.resolve_scene(context, pass)
			features.resolve_scene(context, pass)
			assert(pass.target == scene and not next(textures))
			features.render_after_scene(context, pass)
			features.render_after_scene(context, pass)
			assert(not next(textures) and active == "window")
		end
		local info = dof.get_diagnostics()
		local glow, auto = bloom.get_diagnostics(), exposure.get_diagnostics()
		local presented = context.camera and hdr.get_diagnostics().available
		assert(info.available == expected, info.reason)
		assert(#draws == auto.passes + info.passes + glow.passes + (presented and 1 or 0))
		if presented then assert(draws[#draws].target == "window") end
		if not expected then
			assert(info.reason and info.passes == 0 and info.target_bytes == 0)
			assert(not pass or pass.resolved_color == incoming)
			for _, id in ipairs(views) do assert(not features.get_debug_source(context, id)) end
			return info
		end
		local first, last = auto.passes + 1, auto.passes + info.passes
		local result = pass.resolved_color
		assert(result and result ~= scene and result ~= incoming and draws[last].target == result)
		assert(draws[last].name == "drp_dof_composite" and draws[last].inputs.dof_source == source)
		assert(draws[last].width == context.viewport.width and draws[last].height == context.viewport.height)
		if auto.available then assert(draws[1].inputs.exposure_source == source) end
		if glow.available then assert(draws[last + 1].inputs.bloom_source == result) end
		local bytes, count, seen = 0, 0, {}
		for i = first, last do
			local draw = draws[i]
			assert(draw.name:match("^drp_dof_") and draw.target ~= scene)
			if not seen[draw.target] then
				bytes, count = bytes + draw.width * draw.height * 8, count + 1
			end
			seen[draw.target] = draw
		end
		assert(bytes == info.target_bytes)
		assert(allocated - deleted == 1 + count + glow.passes + (auto.available and 5 or 0))
		local low = info.quality == "low"
		local stride = low and 4 or 2
		for i = first, last do
			local grid = draws[i].constants.dof_grid
			assert(grid.x == stride and grid.x * grid.y == 16)
		end
		local debug_targets = {}
		for _, id in ipairs(views) do
			local view = features.get_debug_source(context, id)
			if id == "dof.near" and not info.foreground then
				assert(not view)
			else
				local divisor = id == "dof.tiles" and 16 or stride
				assert(view and seen[view.target] and view.attachment == graphics.BUFFER_TYPE_COLOR0_BIT)
				assert(view.width == math.ceil(context.viewport.width / divisor))
				assert(view.height == math.ceil(context.viewport.height / divisor))
				debug_targets[id] = view.target
			end
		end
		local coc, tiles = debug_targets["dof.coc"], debug_targets["dof.tiles"]
		assert(seen[coc].inputs.dof_depth == scene)
		check_lens(context, info, seen[coc].constants.dof_lens)
		assert(seen[tiles].name == "drp_dof_dilate" and seen[seen[tiles].inputs.dof_tiles].inputs.dof_coc == coc)
		local composite = draws[last].inputs
		assert(composite.dof_depth == scene and composite.dof_far == debug_targets["dof.far"])
		-- Low reuses two quarter-resolution targets between the two fields.
		local levels = low and 2 or info.pyramid_levels
		if low then
			assert(not info.gather_taps and not info.pyramid_levels)
			local radius = math.min(64, info.max_blur_radius * context.viewport.height / 1080)
			assert(info.axis_taps == 1 + 2 * math.ceil(radius / 8))
		else
			assert(not info.axis_taps)
		end
		assert((submitted["/drp/features/dof/blur.materialc"] == true) == low)
		assert((submitted["/drp/features/dof/gather.materialc"] == true) == not low)
		local fields = info.foreground and 2 or 1
		assert(info.passes == 4 + fields * (levels + 1))
		assert(count == 4 + fields + levels)
		assert((submitted["/drp/features/dof/down.materialc"] == true) == (not low and levels > 1))
		if info.foreground then
			assert(composite.dof_near == debug_targets["dof.near"] and composite.dof_far ~= composite.dof_near)
			-- The far field can reuse every active level after the near gather.
			local before_far = {}
			for i = first, first + 3 + levels do before_far[draws[i].target] = draws[i] end
			for i = first + 3, first + 2 + levels do
				assert(draws[i].target == draws[i + levels + 1].target)
			end
			check_field(before_far, composite.dof_near, -1, source, scene, coc, tiles, info)
		else
			assert(composite.dof_near == composite.dof_far)
		end
		check_field(seen, composite.dof_far, 1, source, scene, coc, tiles, info)
		local field = seen[composite.dof_far].constants.dof_field
		if not low and info.max_blur_radius * context.viewport.height / 1080 >= 64 then
			assert(field.y == 8 and field.z == 217)
		end
		return info
	end

	local d = settings.dof
	assert(not frame(false).enabled and allocated == 1)
	assert(not targets[scene].BUFFER_TYPE_DEPTH_BIT.flags)
	assert(d.quality == "high")
	assert(d.focus_distance == 3 and d.aperture == 2.8 and d.sensor_width == 36)
	assert(d.foreground and d.background and d.max_blur_radius == 24)

	-- A rejected depth texture must leave a usable, ordinary HDR scene.
	settings.post.dof, fail_at = true, attempts + 1
	assert(frame(false, "resolved").enabled and hdr.get_diagnostics().available)
	assert(not targets[scene].BUFFER_TYPE_DEPTH_BIT.flags and allocated - deleted == 1)
	local before = attempts
	fail_at = nil
	frame(false)
	assert(attempts == before, "do not retry rejected depth every frame")
	settings.post.dof = false
	frame(false)
	assert(attempts == before, "the HDR fallback already has ordinary depth")
	settings.post.dof = true
	frame(true)
	assert(targets[scene].BUFFER_TYPE_DEPTH_BIT.min_filter == graphics.TEXTURE_FILTER_NEAREST)
	before = attempts
	frame(true, "resolved")
	assert(attempts == before, "stable scene and post targets should be reused")

	-- Raw profile overrides bypass the interactive controls.
	d.focus_distance, d.aperture, d.sensor_width, d.max_blur_radius = 0 / 0, 0, math.huge, 99
	d.foreground = false
	local info = frame(true)
	assert(info.focus_distance == 3 and info.aperture == 0.7 and info.sensor_width == 36)
	assert(info.max_blur_radius == 48 and not info.foreground and info.background)
	d.foreground, d.background = true, false
	info = frame(true, "resolved")
	assert(info.foreground and not info.background and info.passes == 12)
	-- The background fill still runs under blurred foreground silhouettes.
	assert(info.pyramid_levels == 3 and info.gather_taps == 91)
	d.foreground = false
	assert(frame(false).enabled)
	d.foreground, d.background, d.max_blur_radius = true, true, 0
	assert(frame(false).enabled and allocated - deleted == 1)
	d.focus_distance, d.aperture, d.sensor_width, d.max_blur_radius = 0.1, 16, 50, 48
	camera.projection.m00 = 5
	frame(false) -- focus is inside the 125 mm focal length
	camera.projection.m00 = 1.5
	context.viewport = { width = 3840, height = 2160 }
	frame(true)
	d.focus_distance, d.aperture, d.sensor_width, d.max_blur_radius = 4, 2, 36, 24

	-- Test both sides of each reconstruction threshold and changing
	-- foreground independently, including target trimming and debug views.
	context.viewport = { width = 1920, height = 1080 }
	for _, pair in ipairs({ { 10, 1 }, { 11, 2 }, { 20, 2 }, { 21, 3 }, { 24, 3 }, { 48, 3 } }) do
		d.max_blur_radius = pair[1]
		local both = frame(true)
		assert(both.pyramid_levels == pair[2] and both.gather_taps == (pair[1] > 40 and 127 or 91))
		d.foreground = false
		local background = frame(true)
		assert(both.target_bytes - background.target_bytes == 960 * 540 * 8)
		assert(both.passes - background.passes == pair[2] + 1)
		d.foreground = true
	end
	d.max_blur_radius = 24
	local full = frame(true)
	assert(full.passes == 12 and full.target_bytes == 34604160)
	d.quality = "low"
	local low = frame(true, "resolved")
	assert(low.quality == "low" and low.passes == 10 and low.target_bytes == 21903360 and low.axis_taps == 7)
	before = attempts
	d.focus_distance, d.aperture, d.max_blur_radius = 1.18, 0.7, 48
	assert(frame(true).axis_taps == 13 and attempts == before)
	d.foreground = false
	local far = frame(true)
	assert(far.passes == 7 and low.target_bytes - far.target_bytes == 480 * 270 * 8)
	d.foreground, d.background = true, false
	assert(frame(true).passes == 10)
	d.foreground = false
	frame(false)
	d.foreground, d.background = true, true
	context.viewport = { width = 961, height = 541 }
	settings.exposure.enabled, settings.bloom.enabled = true, true
	frame(true, "resolved")
	settings.exposure.enabled, settings.bloom.enabled = false, false
	context.viewport = { width = 3840, height = 2160 }
	assert(frame(true).axis_taps == 17)
	d.focus_distance, d.aperture, d.max_blur_radius, d.quality = 4, 2, 24, "invalid"
	assert(frame(true).quality == "high")
	d.quality = "high"
	context.viewport = { width = 1280, height = 720 }
	assert(frame(true).passes == 10)
	context.viewport = { width = 3840, height = 2160 }

	-- Meter the sharp scene first, then bloom and present the blurred scene.
	settings.exposure.enabled, settings.bloom.enabled = true, true
	frame(true, "resolved")
	assert(pass.exposure and pass.bloom and draws[#draws].name == "drp_exposure_composite")
	settings.exposure.enabled, settings.bloom.enabled = false, false
	context.camera = nil
	frame(false)
	context.camera, camera.projection.m32 = camera, 0
	frame(false)
	camera.projection.m32, camera.far = -1, camera.near
	frame(false)
	camera.far = 100
	for _, key in ipairs({ "max_samplers_per_stage", "max_textures_per_stage" }) do
		limits[key] = 4
		frame(false, "resolved")
		d.quality = "low"
		frame(true, "resolved")
		limits[key] = 3
		frame(false, "resolved")
		d.quality = "high"
		limits[key] = 5
	end
	support.sampleable_depth = false
	frame(false)
	assert(not targets[scene].BUFFER_TYPE_DEPTH_BIT.flags)
	context.capabilities.strict, support.sampleable_depth = true, nil
	frame(false)
	context.capabilities.strict, support.sampleable_depth = false, true
	settings.rendering.hdr = false
	frame(false)
	assert(not next(targets))
	settings.rendering.hdr, context.debug = true, { bypass_post = true }
	frame(false)
	context.debug = nil
	fail_material = "/drp/features/dof/composite.materialc"
	frame(false, "resolved")
	fail_material = nil
	frame(true)

	-- Failed leases must be returned to the pool before any post draws.
	context.viewport = { width = 803, height = 601 }
	fail_at = attempts + 4
	frame(false)
	assert(allocated - deleted == 1)
	before, fail_at = attempts, nil
	frame(false)
	assert(attempts == before)
	-- Changing the allocation layout must invalidate the failed lease.
	d.foreground = false
	assert(frame(true).passes == 7)
	d.foreground = true
	context.transition = {}
	frame(true)
	context.transition = nil
	-- Both tiers use one source level here. A failed Low lease must
	-- still be retried on High, even at the same viewport and cap.
	d.max_blur_radius, d.quality = 6, "low"
	context.viewport = { width = 805, height = 603 }
	fail_at = attempts + 6
	frame(false)
	before, fail_at = attempts, nil
	frame(false)
	assert(attempts == before and allocated - deleted == 1)
	d.quality = "high"
	assert(frame(true).pyramid_levels == 1)
	d.quality = "low"
	fail_material = "/drp/features/dof/blur.materialc"
	frame(false, "resolved")
	fail_material = nil
	context.viewport = { width = 1, height = 1 }
	frame(true)
	d.quality = "high"
	frame(true)
	settings.post.dof = false
	frame(false, "resolved")
	assert(allocated - deleted == 1 and not targets[scene].BUFFER_TYPE_DEPTH_BIT.flags)
	features.finalize(context)
	assert(not next(targets) and allocated == deleted)
	resources.reset()
	for _, name in ipairs(names) do _G[name] = saved[name] end
	return true
end

return M
