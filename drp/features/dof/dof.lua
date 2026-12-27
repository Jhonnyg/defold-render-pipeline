local config = require("drp.internal.config")
local native = require("drp.internal.native")
local post = require("drp.internal.post")
local resources = require("drp.internal.resources")

local M = { name = "dof", label = "DoF", requirements = { "float_render_targets", "sampleable_depth" } }
local state = {}
local stages = { "coc", "tiles", "dilate", "prefilter", "down", "gather", "blur", "composite" }
local controls = {
	-- Key, label, default, minimum, maximum, step, slider scale.
	{ "enabled", "Enabled", false },
	{ "focus_distance", "Focus (m)", 3, 0.1, 10000, 0.01, "log" },
	{ "aperture", "Aperture (f/)", 2.8, 0.7, 32, 0.1, "log" },
	{ "sensor_width", "Sensor (mm)", 36, 8, 70, 0.5 },
	{ "max_blur_radius", "Radius (1080p)", 24, 0, 48, 1 },
	{ "foreground", "Foreground", true },
	{ "background", "Background", true },
}

local function finite(v)
	return type(v) == "number" and v == v and math.abs(v) < math.huge
end

local function number(v, entry)
	if not finite(v) then return entry[3] end
	return math.max(entry[4], math.min(entry[5], v))
end

function M.get_properties()
	local properties = {}
	for i, entry in ipairs(controls) do
		local key, label, default, lo, hi, step, scale = unpack(entry)
		local path = "drp.dof_" .. key
		local property = {
			id = key, type = type(default), diagnostic_key = key, ui = { label = label },
			path = key == "enabled" and "post.dof" or "dof." .. key,
		}
		if lo then
			property.default = number(tonumber(config.string(path, "")), entry)
			property.limits = { min = lo, max = hi }
			property.ui.min, property.ui.max, property.ui.step, property.ui.scale = lo, hi, step, scale
		else
			property.default = config.boolean(path, default)
		end
		properties[i] = property
	end
	table.insert(properties, 2, {
		id = "quality", type = "enum", path = "dof.quality", diagnostic_key = "quality",
		default = config.string("drp.dof_quality", "high"):lower() == "low" and "low" or "high",
		options = { "low", "high" }, ui = { label = "Quality" },
	})
	return properties
end

function M.initialize()
	assert(resources.declare("dof.layers", { type = "render_target", owner = "dof", color = "rgba16f" }))
	state = { targets = {}, predicates = {}, constants = {} }
	if _G.render and _G.graphics and _G.vmath then
		for _, stage in ipairs(stages) do
			state.predicates[stage] = render.predicate({ "drp_dof_" .. stage })
		end
	end
end

local function prepare(context, outputs)
	if not state.enabled then return "disabled by profile" end
	if not state.foreground and not state.background then return "both fields disabled" end
	if state.max_blur_radius == 0 then return "zero blur radius" end
	if not outputs or not outputs.linear_target then return "requires active HDR" end
	if not outputs.sampleable_depth then return "requires sampleable HDR depth" end
	local camera = context.camera
	local p = camera and camera.projection
	if not p or not finite(p.m00) or p.m00 <= 0 or p.m32 ~= -1
		or not finite(camera.near) or not finite(camera.far) or camera.near <= 0 or camera.far <= camera.near then
		return "requires a perspective camera with a positive depth range"
	end
	local limits = (context.capabilities or {}).limits or {}
	local low = state.quality == "low"
	local samplers = low and 4 or 5
	if (limits.max_textures_per_stage or 5) < samplers or (limits.max_samplers_per_stage or 5) < samplers then
		return low and "depth of field requires four samplers" or "depth of field requires five samplers"
	end
	local width, height = context.viewport.width, context.viewport.height
	-- Thin lens, in metres. The projection already includes aspect and FOV.
	-- Radius in pixels = K * (1 - focus / viewDepth). Reciprocal depth
	-- is affine in the hardware depth sample for a perspective projection.
	local sensor = state.sensor_width * 0.001
	local focal = 0.5 * sensor * p.m00
	state.focal_length = focal * 1000
	if state.focus_distance <= focal then return "focus must be beyond the focal length" end
	local k = 0.5 * width * focal * focal / (sensor * state.aperture * (state.focus_distance - focal))
	state.radius = math.min(64, state.max_blur_radius * height / 1080)
	-- Full-resolution pixels per layer texel, layer texels per 16 px tile.
	local stride = low and 4 or 2
	state.grid = vmath.vector4(stride, 16 / stride, 0, 0)
	-- The cap sets the maximum sample budget. Pulling focus never
	-- changes the tap grid or the temporary target layout.
	if low then
		-- Each bilinear pair covers two quarter-resolution texels per side.
		state.pairs = math.ceil(state.radius / 8)
		state.taps, state.levels = 1 + 2 * state.pairs, 1
	else
		state.rings = math.max(5, math.ceil(state.radius / 8))
		state.taps = 1 + 3 * state.rings * (state.rings + 1)
		-- gather.fp crossfades at log2(spacing * 0.55). Only build levels
		-- that can contribute at the widest spacing this frame.
		local footprint = state.radius * 0.55 / (state.rings + 0.5)
		state.levels = footprint > 2 and 3 or footprint > 1 and 2 or 1
	end
	state.lens = vmath.vector4(k * (1 - state.focus_distance / camera.far),
		k * state.focus_distance * (1 / camera.near - 1 / camera.far),
		state.foreground and -state.radius or 0, state.background and state.radius or 0)
	-- Retry after a quality, level count or foreground change, even
	-- when the viewport remains the same.
	local failure = state.failure
	if failure and failure.width == width and failure.height == height
		and failure.quality == state.quality and failure.levels == state.levels
		and failure.foreground == state.foreground then
		return failure.reason
	end
	for _, stage in ipairs(stages) do
		if (stage ~= "down" or state.levels > 1) and (stage ~= "gather" or not low)
			and (stage ~= "blur" or low) then
			local ok, err = native.submit_fullscreen("/drp/features/dof/" .. stage .. ".materialc")
			if not ok then return "DoF submission failed: " .. tostring(err) end
		end
	end
end

-- The two fields keep independent premultiplied color. Entries are target
-- name, dimension divisor and (for reusable scratch) minimum level count.
local high_layout = {
	{ "coc", 2 }, { "tiles", 16 }, { "dilate", 16 },
	{ "near1", 2, 1 }, { "near2", 4, 2 }, { "near3", 8, 3 }, { "near", 2 },
	{ "far1", 2, 1 }, { "far2", 4, 2 }, { "far3", 8, 3 }, { "far", 2 }, { "result", 1 },
}

local low_layout = {
	{ "coc", 4 }, { "tiles", 16 }, { "dilate", 16 },
	{ "near1", 4, 1 }, { "near2", 4, 1 }, { "near", 4 },
	{ "far1", 4, 1 }, { "far2", 4, 1 }, { "far", 4 }, { "result", 1 },
}

function M.begin_frame(context, outputs)
	local settings = context.profile.settings
	local lens = type(settings.dof) == "table" and settings.dof or {}
	state.enabled = (settings.post or {}).dof == true
	state.quality = lens.quality == "low" and "low" or "high"
	for i = 2, #controls do
		local entry = controls[i]
		local key = entry[1]
		if entry[4] then state[key] = number(lens[key], entry)
		else state[key] = lens[key] ~= false end
	end
	state.source, state.produced, state.focal_length = nil, nil, nil
	state.passes, state.bytes = 0, 0
	for key in pairs(state.targets) do state.targets[key] = nil end
	if context.transition or not state.enabled then state.failure = nil end
	state.reason = prepare(context, outputs)
	if state.reason then return end
	local width, height = context.viewport.width, context.viewport.height
	state.failure = nil
	for _, entry in ipairs(state.quality == "low" and low_layout or high_layout) do
		local name, divisor, level = unpack(entry)
		if (state.foreground or not name:match("^near")) and (not level or level <= state.levels) then
			local w, h = math.ceil(width / divisor), math.ceil(height / divisor)
			local lifetime = level and outputs.lifetimes["dof." .. name] or nil
			local target, reason, reused = post.acquire(w, h, graphics.TEXTURE_FORMAT_RGBA16F, lifetime)
			if not target then
				for key, t in pairs(state.targets) do
					post.cancel(t)
					state.targets[key] = nil
				end
				state.failure = { width = width, height = height, reason = reason,
					quality = state.quality, levels = state.levels, foreground = state.foreground }
				state.bytes, state.reason = 0, reason
				return
			end
			state.targets[name] = target
			if not reused then state.bytes = state.bytes + w * h * 8 end
		end
	end
	state.source = outputs.linear_target
end

local function draw(stage, dest, inputs, field)
	local name = "drp_dof_" .. stage
	local index = state.passes + 1
	local constants = state.constants[index] or render.constant_buffer()
	state.constants[index] = constants
	constants.dof_lens = state.lens
	constants.dof_grid = state.grid
	if field then constants.dof_field = field end
	render.set_render_target(dest.target)
	render.set_viewport(0, 0, dest.width, dest.height)
	for key, source in pairs(inputs) do
		local depth = key == "dof_depth"
		render.enable_texture(key, source, depth and graphics.BUFFER_TYPE_DEPTH_BIT or graphics.BUFFER_TYPE_COLOR0_BIT)
	end
	render.enable_material(name)
	render.draw(state.predicates[stage], { constants = constants })
	render.disable_material()
	for key in pairs(inputs) do render.disable_texture(key) end
	state.passes = index
end

function M.build(graph)
	graph:hook("begin_frame", { optional = { "hdr.target" } })
	if not graph:setting("post", "dof") then return end

	local function stage(name, reads, execute, optional)
		graph:pass({
			name = "dof." .. name, stage = "resolve_scene", reads = reads, optional = optional,
			writes = { name == "composite" and "scene.lens" or "dof." .. name },
			keep = name == "composite",
			execute = function(context, pass, frame)
				if not state.source or not pass.rendered or pass.target ~= state.source or state.produced then return end
				execute(state.targets, pass.resolved_color or pass.target, pass, context, frame)
			end,
		})
	end

	-- Meter sharp, temporally resolved color before the lens changes it.
	stage("coc", { "scene.depth" }, function(t)
		post.fullscreen()
		draw("coc", t.coc, { dof_depth = state.source })
	end, { "scene.resolved", "scene.blurred", "post.exposure" })
	stage("tiles", { "dof.coc" }, function(t)
		draw("tiles", t.tiles, { dof_coc = t.coc.target })
	end)
	stage("dilate", { "dof.tiles" }, function(t)
		draw("dilate", t.dilate, { dof_tiles = t.tiles.target })
	end)

	local low = graph:setting("dof", "quality") == "low"
	local function field(layer, direction)
		local a, b, c = layer .. "1", layer .. "2", layer .. "3"
		stage(a, { "scene.color", "scene.depth", "dof.dilate" }, function(t, source)
			if low then
				state[layer] = vmath.vector4(direction, state.pairs, 1, 0)
			else
				state[layer] = vmath.vector4(direction, state.rings, state.taps, state.levels - 1)
			end
			draw("prefilter", t[a], { dof_source = source, dof_depth = state.source }, state[layer])
		end, { "scene.resolved", "scene.blurred" })
		if low then
			stage(b, { "dof." .. a, "dof.coc", "dof.dilate" }, function(t)
				draw("blur", t[b], {
					dof_source = t[a].target, dof_coc = t.coc.target, dof_tiles = t.dilate.target,
				}, state[layer])
			end)
			stage(layer, { "dof." .. b, "dof.coc", "dof.dilate" }, function(t)
				draw("blur", t[layer], {
					dof_source = t[b].target, dof_coc = t.coc.target, dof_tiles = t.dilate.target,
				}, vmath.vector4(direction, state.pairs, 0, 1))
			end)
			return
		end
		stage(b, { "dof." .. a }, function(t)
			if t[b] then draw("down", t[b], { dof_source = t[a].target }) end
		end)
		stage(c, { "dof." .. b }, function(t)
			if t[c] then draw("down", t[c], { dof_source = t[b].target }) end
		end)
		stage(layer, { "dof." .. a, "dof." .. b, "dof." .. c, "dof.coc", "dof.dilate" }, function(t)
			-- Keep every sampler bound even when the LOD cap excludes a level.
			draw("gather", t[layer], {
				dof_half = t[a].target, dof_quarter = (t[b] or t[a]).target, dof_eighth = (t[c] or t[b] or t[a]).target,
				dof_coc = t.coc.target, dof_tiles = t.dilate.target,
			}, state[layer])
		end)
	end
	local inputs = { "scene.color", "scene.depth", "dof.far" }
	if graph:setting("dof", "foreground") ~= false then
		field("near", -1)
		inputs[#inputs + 1] = "dof.near"
	end
	-- Even with background blur off, the far layer supplies focused color
	-- behind the edges of blurred foreground objects.
	field("far", 1)
	stage("composite", inputs, function(t, source, pass, context)
		draw("composite", t.result, {
			dof_source = source, dof_depth = state.source, dof_near = (t.near or t.far).target, dof_far = t.far.target,
		})
		pass.resolved_color = t.result.target
		state.produced = context.frame
	end, { "scene.resolved", "scene.blurred" })
end

function M.get_debug_views()
	return {
		{ id = "dof.coc", label = "Focus / CoC", kind = "texture",
		  description = "Orange foreground, blue background and black in focus." },
		{ id = "dof.tiles", label = "DoF tiles", kind = "texture",
		  description = "Blur bounds after foreground dilation. Black tiles skip gathering." },
		{ id = "dof.near", label = "Near bokeh", kind = "texture",
		  description = "Foreground blur multiplied by its coverage." },
		{ id = "dof.far", label = "Far bokeh", kind = "texture",
		  description = "Background before the full-resolution composite." },
	}
end

local debug_targets = { coc = "coc", tiles = "dilate", near = "near", far = "far" }

function M.get_debug_source(context, id)
	if not state.produced or state.produced ~= context.frame then return nil, state.reason or "DoF did not run" end
	local key = id:match("^dof%.(%a+)$")
	if key == "near" and not state.foreground then return nil, "foreground blur disabled" end
	local entry = state.targets[debug_targets[key]]
	if not entry then return nil, "unknown DoF view" end
	return { target = entry.target, width = entry.width, height = entry.height,
		attachment = graphics.BUFFER_TYPE_COLOR0_BIT, far = state.radius,
		mode = (key == "coc" or key == "tiles") and id or "hdr" }
end

function M.get_diagnostics()
	local info = {
		available = state.produced ~= nil, reason = state.reason, focal_length = state.focal_length,
		quality = state.quality, passes = state.passes or 0, target_bytes = state.bytes or 0,
	}
	if info.available then
		local unit = "taps"
		if state.quality == "low" then
			info.axis_taps, unit = state.taps, "taps/axis"
		else
			info.gather_taps, info.pyramid_levels = state.taps, state.levels
		end
		info.debug_note = ("%s  |  %.1f mm  |  %.1f px  |  %d %s  |  %.1f MiB"):format(
			state.quality, state.focal_length, state.radius, state.taps, unit, state.bytes / 1048576)
	end
	for _, entry in ipairs(controls) do info[entry[1]] = state[entry[1]] end
	return info
end

function M.finalize()
	resources.remove("dof.layers")
	state = {}
end

return M
