local camera = require("drp.internal.camera")
local config = require("drp.internal.config")
local native = require("drp.internal.native")
local post = require("drp.internal.post")
local resources = require("drp.internal.resources")

local M = { name = "motion_blur", label = "Motion blur", requirements = { "float_render_targets", "sampleable_depth" } }
local stages = { "tiles", "neighbor", "gather" }
local state = {}

local function bounded(value, default, limit)
	if type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then return default end
	return math.max(0, math.min(value, limit))
end

function M.get_properties()
	return {
		{ id = "enabled", type = "boolean", path = "motion_blur.enabled", diagnostic_key = "enabled",
		  default = config.boolean("drp.motion_blur_enabled", false), ui = { label = "Enabled" } },
		{ id = "shutter_angle", type = "number", path = "motion_blur.shutter_angle", diagnostic_key = "shutter_angle",
		  default = bounded(tonumber(config.string("drp.motion_blur_shutter_angle", "")), 180, 360),
		  limits = { min = 0, max = 360 }, ui = { label = "Shutter (degrees)", min = 0, max = 360, step = 1 } },
		{ id = "max_radius", type = "number", path = "motion_blur.max_radius", diagnostic_key = "max_radius",
		  default = bounded(tonumber(config.string("drp.motion_blur_max_radius", "")), 16, 32),
		  limits = { min = 0, max = 32 }, ui = { label = "Radius (1080p)", min = 0, max = 32, step = 1 } },
		{ id = "motion_vectors", type = "boolean", path = "motion_blur.motion_vectors", diagnostic_key = "motion_vectors",
		  default = config.boolean("drp.motion_blur_motion_vectors", true), ui = { label = "Model motion" } },
		{ id = "transparent", type = "boolean", path = "motion_blur.transparent", diagnostic_key = "transparent",
		  default = config.boolean("drp.motion_blur_transparent", true), ui = { label = "Transparent motion" } },
	}
end

function M.initialize()
	state = { targets = {}, predicates = {} }
	assert(resources.declare("motion_blur.result", { type = "render_target", owner = M.name, color = "rgba16f" }))
	if _G.render and _G.graphics and _G.vmath then
		for _, stage in ipairs(stages) do
			state.predicates[stage] = render.predicate({ "drp_motion_blur_" .. stage })
		end
		state.constants = render.constant_buffer()
	end
end

function M.reset()
	state.previous = nil
end

function M.on_message(_, id)
	if id == hash("drp_reset_motion_blur") then M.reset() end
end

local function unsupported(context)
	local features = (context.capabilities or {}).features or {}
	local limits = (context.capabilities or {}).limits or {}
	if features.sampleable_depth == false then return "requires sampleable HDR depth" end
	if (limits.max_textures_per_stage or 4) < 4 or (limits.max_samplers_per_stage or 4) < 4 then
		return "motion blur needs four texture samplers"
	end
	local c = context.camera
	if not c or not c.projection or not c.view or not c.near or not c.far
		or not (c.near > 0 and c.far > c.near and c.far < math.huge) then
		return "requires a camera with a positive depth range"
	end
end

local function prepare(context, frame)
	if not state.enabled then return "disabled by profile" end
	if state.shutter_angle == 0 or state.max_radius == 0 then return "zero shutter or radius" end
	if not frame.linear_target then return "requires active HDR" end
	if not frame.sampleable_depth then return "requires sampleable HDR depth" end
	local reason = unsupported(context)
	if reason then return reason end

	local width, height = context.viewport.width, context.viewport.height
	if state.failure and state.failure.width == width and state.failure.height == height then
		return state.failure.reason
	end
	state.failure = nil
	for _, stage in ipairs(stages) do
		local ok, err = native.submit_fullscreen("/drp/features/motion_blur/" .. stage .. ".materialc")
		if not ok then return "motion blur submission failed: " .. tostring(err) end
	end
	for _, stage in ipairs(stages) do
		local divisor = stage == "gather" and 1 or 8
		local w, h = math.ceil(width / divisor), math.ceil(height / divisor)
		local entry, err = post.acquire(w, h, graphics.TEXTURE_FORMAT_RGBA16F)
		if not entry then
			for _, target in pairs(state.targets) do post.cancel(target) end
			state.targets, state.bytes = {}, 0
			state.failure = { width = width, height = height, reason = err }
			return err
		end
		state.targets[stage] = entry
		state.bytes = state.bytes + w * h * 8
	end
	if state.width ~= width or state.height ~= height then M.reset() end
	state.width, state.height = width, height
	state.radius = math.min(32, state.max_radius * height / 1080)
	state.source = frame.linear_target
end

function M.begin_frame(context, frame)
	local settings = context.profile.settings.motion_blur
	if type(settings) ~= "table" then settings = {} end
	state.enabled = settings.enabled == true
	state.shutter_angle = bounded(settings.shutter_angle, 180, 360)
	state.max_radius = bounded(settings.max_radius, 16, 32)
	state.models = settings.motion_vectors ~= false
	state.transparent = settings.transparent ~= false
	state.source, state.produced, state.motion_reason = nil, nil, nil
	state.motion_vectors, state.history_valid = false, false
	state.passes, state.bytes = 0, 0
	for key in pairs(state.targets) do state.targets[key] = nil end
	if context.transition or not state.enabled then state.failure = nil end
	state.reason = prepare(context, frame)
	if state.source and state.models and state.transparent then frame.transparent_motion_requested = true end
	if state.reason or camera.profile_changed(context.transition) or (context.dt or 0) > 0.25 then M.reset() end
end

local function draw(stage, inputs)
	local dest = state.targets[stage]
	render.set_render_target(dest.target)
	render.set_viewport(0, 0, dest.width, dest.height)
	for key, source in pairs(inputs) do
		local depth = key == "blur_depth"
		render.enable_texture(key, source, depth and graphics.BUFFER_TYPE_DEPTH_BIT or graphics.BUFFER_TYPE_COLOR0_BIT)
	end
	render.enable_material("drp_motion_blur_" .. stage)
	render.draw(state.predicates[stage], { constants = state.constants })
	render.disable_material()
	for key in pairs(inputs) do render.disable_texture(key) end
	state.passes = state.passes + 1
end

local function tiles(context, pass, frame)
	if not state.source or not pass.rendered or pass.target ~= state.source or state.produced then return end
	local c, previous = context.camera, state.previous
	state.motion_vectors = state.models and frame["scene.motion"] ~= nil
	state.history_valid = not camera.is_cut(c, context.frame, previous) and previous.models == state.motion_vectors
	state.previous, state.produced = camera.history(c, context.frame), context.frame
	state.previous.models = state.motion_vectors
	if not state.models then state.motion_reason = "disabled by profile"
	elseif not state.motion_vectors then state.motion_reason = frame.motion_reason or "no model motion" end
	-- Seed the camera on a cut. Leave the (possibly TAA-resolved) color intact.
	if not state.history_valid then return end

	local constants, p = state.constants, c.projection
	constants.blur_reprojection = previous.vp * vmath.inv(state.previous.vp)
	constants.blur_projection = vmath.vector4(p.m22, p.m23, p.m32, p.m33)
	constants.blur_viewport = vmath.vector4(state.width, state.height, pass.jitter_x or 0, pass.jitter_y or 0)
	-- A centered shutter covers half of its total travel on each side.
	constants.blur_settings = vmath.vector4(state.shutter_angle / 720, state.radius, state.motion_vectors and 1 or 0, 0)
	post.fullscreen()
	draw("tiles", { blur_depth = state.source, blur_motion = state.motion_vectors and frame["scene.motion"] or state.source })
end

local function neighbor()
	if state.passes == 1 then draw("neighbor", { blur_tiles = state.targets.tiles.target }) end
end

local function gather(_, pass, frame)
	if state.passes ~= 2 then return end
	draw("gather", {
		blur_color = pass.resolved_color or pass.target, blur_depth = state.source,
		blur_motion = state.motion_vectors and frame["scene.motion"] or state.source,
		blur_neighbor = state.targets.neighbor.target,
	})
	pass.resolved_color = state.targets.gather.target
	frame["scene.blurred"] = pass.resolved_color
end

local function accepts(name, context, preparing)
	if name ~= "scene.motion" then return true end
	if preparing then
		local settings = context.profile.settings
		return (settings.rendering or {}).hdr == true and not unsupported(context)
	end
	return state.source ~= nil
end

-- Only crossing zero changes the graph. Editing the shutter or radius
-- while the effect is active must not rebuild the plan.
local function nonzero(value)
	return type(value) ~= "number" or value > 0
end

function M.build(graph)
	local active = graph:setting("motion_blur", "enabled") and graph:setting("motion_blur", "shutter_angle", nonzero)
		and graph:setting("motion_blur", "max_radius", nonzero)
	local models = active and graph:setting("motion_blur", "motion_vectors") ~= false
	graph:hook("begin_frame", { optional = models and { "hdr.target", "motion.target" } or { "hdr.target" } })
	if not active then return end
	local optional = { "scene.resolved", "post.exposure" }
	if models then optional[#optional + 1] = "scene.motion" end
	graph:pass({ name = "motion_blur.tiles", stage = "resolve_scene", reads = { "scene.depth" },
		optional = optional, accepts = accepts, writes = { "motion_blur.tiles" }, execute = tiles })
	graph:pass({ name = "motion_blur.neighbor", stage = "resolve_scene", reads = { "motion_blur.tiles" },
		writes = { "motion_blur.neighbor" }, execute = neighbor })
	graph:pass({ name = "motion_blur.gather", stage = "resolve_scene", keep = true,
		reads = { "scene.color", "scene.depth", "motion_blur.neighbor" }, optional = optional,
		accepts = accepts, writes = { "scene.blurred" }, execute = gather })
end

function M.get_debug_views()
	return {
		{ id = "motion_blur.tiles", label = "Shutter motion", kind = "texture",
		  description = "Fastest exposure displacement per 8x8 tile, including camera motion." },
		{ id = "motion_blur.result", label = "Motion blur result", kind = "texture",
		  description = "Blurred HDR scene before depth of field and bloom." },
	}
end

function M.get_debug_source(context, id)
	if id ~= "motion_blur.tiles" and id ~= "motion_blur.result" then return nil, "unknown motion blur view" end
	if state.produced ~= context.frame or state.passes ~= 3 then
		return nil, state.reason or "waiting for consecutive frames"
	end
	local tiles = id == "motion_blur.tiles"
	local entry = tiles and state.targets.tiles or state.targets.gather
	return { target = entry.target, width = entry.width, height = entry.height,
		attachment = graphics.BUFFER_TYPE_COLOR0_BIT, mode = tiles and "motion_blur.tiles" or "hdr" }
end

function M.get_diagnostics()
	local info = {
		enabled = state.enabled, available = state.produced ~= nil, reason = state.reason,
		shutter_angle = state.shutter_angle, max_radius = state.max_radius, history_valid = state.history_valid,
		motion_vectors = state.motion_vectors, motion_reason = state.motion_reason,
		transparent = state.motion_vectors and state.transparent,
		passes = state.passes or 0, target_bytes = state.bytes or 0,
	}
	if info.available then
		info.debug_note = ("%s  |  %.1f px  |  %.1f MiB"):format(
			state.motion_vectors and "Camera + models" or "Camera only", state.radius, state.bytes / 1048576)
	end
	return info
end

function M.finalize()
	resources.remove("motion_blur.result")
	state = {}
end

return M
