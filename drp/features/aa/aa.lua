-- TAA resolves scene color before display conversion. SMAA follows it.
local config = require("drp.internal.config")
local native = require("drp.internal.native")
local lookup = require("drp.features.aa.lookup")
local taa = require("drp.features.aa.taa")
local resources = require("drp.internal.resources")

local M = { name = "aa", label = "AA" }
local stages = { "edges", "weights", "blend" }
local targets = { "color", "edges", "weights" }
local state = { width = 0, height = 0 }

-- Use the same defaults in the profile resolver and the debug panel. Invalid
-- project settings must not prevent the entire feature registry from loading.
local function project_default(key, fallback, alternative, other)
	local value = config.string(key, fallback):lower()
	if value == fallback or value == alternative or value == other then return value end
	print(("DRP AA: unknown %s '%s', using %s"):format(key, value, fallback))
	return fallback
end

function M.get_properties()
	return {
		{ id = "method", path = "antialiasing.method", type = "enum",
		  default = project_default("drp.aa_method", "off", "smaa", "taa"),
		  options = { "off", "smaa", "taa" }, diagnostic_key = "method", ui = { label = "Method" } },
		{ id = "quality", path = "antialiasing.quality", type = "enum",
		  default = project_default("drp.aa_quality", "high", "ultra"),
		  options = { "high", "ultra" }, diagnostic_key = "quality", ui = { label = "Quality" } },
		{ id = "motion_vectors", path = "antialiasing.motion_vectors", type = "boolean",
		  default = config.boolean("drp.aa_motion_vectors", true), diagnostic_key = "motion_vectors",
		  ui = { label = "Model motion" } },
	}
end

function M.get_debug_views()
	return {
		{ id = "aa.edges", label = "SMAA edges", kind = "texture",
		  description = "Luma edges along X (red) and Y (green)." },
		{ id = "aa.weights", label = "SMAA weights", kind = "texture",
		  description = "Horizontal (red) and vertical (green) blend weights at 2x gain." },
		{ id = "aa.motion", label = "Motion vectors", kind = "texture",
		  description = "TAA pixel motion. Right is red, left cyan, up green and down magenta." },
		{ id = "aa.motion_dilated", label = "Dilated motion", kind = "texture",
		  description = "Model motion at the closest scene depth. High uses a cross, Ultra uses a 3x3 square." },
	}
end

local function release_targets()
	if state.color then render.set_render_target(render.RENDER_TARGET_DEFAULT) end
	for _, key in ipairs(targets) do
		if state[key] then render.delete_render_target(state[key]) end
		state[key] = nil
	end
	state.width, state.height, state.depth = 0, 0, false
	state.produced = nil
end

function M.initialize()
	taa.initialize()
	state = { width = 0, height = 0, predicates = {} }
	for _, key in ipairs(targets) do
		assert(resources.declare("aa." .. key, { type = "render_target", owner = "aa", color = "rgba8" }))
	end
	if not (_G.render and _G.graphics and _G.vmath) then return end
	for _, key in ipairs(stages) do
		state.predicates[key] = render.predicate({ "drp_smaa_" .. key })
	end
	state.constants = render.constant_buffer()
end

local function unavailable(context)
	if state.method == "off" then return "disabled by profile" end
	if state.method ~= "smaa" and state.method ~= "taa" then return "unsupported AA method" end
	if not state.constants or not native.is_fullscreen_available() then return "fullscreen rendering unavailable" end
	local caps = context.capabilities or {}
	local debug = context.debug or {}
	local lighting = context.profile.settings.lighting or {}
	if debug.bypass_post or (lighting.cluster_debug and (not debug.view or debug.view == "none")) then
		return "scene debug view bypass"
	end
	local size = context.viewport
	if not size or (size.width or 0) < 1 or (size.height or 0) < 1 then return "empty viewport" end
	local limits = caps.limits or {}
	local function exceeds(value, limit) return limit and limit > 0 and value > limit end
	if exceeds(math.max(size.width, size.height), limits.max_texture_size_2d)
		or exceeds(size.width, limits.max_framebuffer_width) or exceeds(size.height, limits.max_framebuffer_height)
		or exceeds(2, limits.max_textures_per_stage) or exceeds(2, limits.max_samplers_per_stage) then
		return "AA exceeds device limits"
	end
end

function M.begin_frame(context, outputs)
	local aa = context.profile.settings.antialiasing
	if type(aa) ~= "table" then aa = {} end
	state.method = aa.method or "off"
	state.quality = aa.quality == "ultra" and "ultra" or "high"
	state.produced, state.prepared = nil, nil
	state.temporal, state.fallback = false, nil
	state.reason = unavailable(context)
	if state.reason then
		taa.release()
		if state.color then release_targets() end
		state.failed = nil
		return
	end
	if not context.camera then
		taa.reset()
		state.reason = "no active scene camera"
		return
	end
	if state.method == "taa" then
		state.fallback = taa.begin_frame(context, state.quality, outputs or {})
		if not state.fallback then
			if state.color then release_targets() end
			state.temporal = true
			return
		end
	end
	taa.release()
	local limit = ((context.capabilities or {}).limits or {}).max_texture_size_2d
	if limit and limit > 0 and limit < 160 then state.reason = "SMAA exceeds device limits" return end
	if not native.has_lookup_textures() then state.reason = "rebuild the DRP extension for SMAA" return end
	if not state.lookup and not (_G.zlib and zlib.inflate) then state.reason = "SMAA lookup requires zlib" return end
	-- All fullscreen entries must be queued before the first scene/depth draw.
	for _, key in ipairs(stages) do
		local ok, err = native.submit_fullscreen("/drp/features/aa/" .. key .. ".materialc")
		if not ok then
			state.reason = "SMAA submission failed: " .. tostring(err)
			return
		end
	end
end

local function allocate(width, height, depth)
	if not state.lookup then state.lookup = assert(native.create_lookup_texture(160, 80, lookup())) end
	for _, key in ipairs(targets) do
		local filter = key == "edges" and graphics.TEXTURE_FILTER_LINEAR or graphics.TEXTURE_FILTER_NEAREST
		local desc = {
			[graphics.BUFFER_TYPE_COLOR0_BIT] = {
				format = graphics.TEXTURE_FORMAT_RGBA, width = width, height = height,
				min_filter = filter, mag_filter = filter, flags = render.TEXTURE_BIT,
				u_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE, v_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE,
			},
		}
		if depth and key == "color" then
			desc[graphics.BUFFER_TYPE_DEPTH_BIT] = { format = graphics.TEXTURE_FORMAT_DEPTH, width = width, height = height }
		end
		state[key] = assert(render.render_target("drp_smaa_" .. key, desc))
	end
	state.width, state.height, state.depth = width, height, depth
end

function M.configure_scene(context, pass)
	if state.reason then return end
	if state.temporal then
		state.reason = taa.configure_scene(context, pass)
		return
	end
	local width, height = context.viewport.width, context.viewport.height
	local depth = not pass.linear_output
	if pass.display_target ~= nil or (depth and pass.target ~= render.RENDER_TARGET_DEFAULT) then
		state.reason = "custom scene output"
		return
	end
	if state.width ~= width or state.height ~= height or state.depth ~= depth then
		local f = state.failed
		if f and not context.transition and f.width == width and f.height == height and f.depth == depth then
			state.reason = f.reason
			return
		end
		release_targets()
		local ok, err = pcall(allocate, width, height, depth)
		if not ok then
			release_targets()
			state.reason = "SMAA target allocation failed: " .. tostring(err)
			state.failed = { width = width, height = height, depth = depth, reason = state.reason }
			return
		end
		state.failed = nil
	end
	local ultra = state.quality == "ultra"
	state.constants.aa_settings = vmath.vector4(1 / width, 1 / height, ultra and 0.05 or 0.1, ultra and 32 or 16)
	-- Only redirect after all resources are ready. Keep the scene depth attachment intact.
	if depth then pass.target = state.color else pass.display_target = state.color end
	state.prepared = pass
end

local function draw(key, target, first, second)
	render.set_render_target(target)
	render.set_viewport(0, 0, state.width, state.height)
	render.enable_texture("aa_" .. first, state[first], graphics.BUFFER_TYPE_COLOR0_BIT)
	if second then render.enable_texture("aa_" .. second, state[second]) end
	render.enable_material("drp_smaa_" .. key)
	render.draw(state.predicates[key], { constants = state.constants })
	render.disable_material()
	if second then render.disable_texture("aa_" .. second) end
	render.disable_texture("aa_" .. first)
end

function M.resolve_scene(context, pass, frame)
	if state.temporal and not state.reason then taa.resolve_scene(context, pass, frame) end
end

function M.on_message(_, message_id)
	if message_id == hash("drp_reset_aa_history") then taa.reset() end
end

function M.render_after_scene(context, pass)
	if state.prepared ~= pass or not pass.rendered or state.produced then return end
	if state.depth then
		if pass.target ~= state.color then return end
	elseif not pass.display_ready or pass.display_target ~= state.color then
		return
	end
	render.set_camera()
	render.set_view(vmath.matrix4())
	render.set_projection(vmath.matrix4())
	render.disable_state(graphics.STATE_DEPTH_TEST)
	render.disable_state(graphics.STATE_STENCIL_TEST)
	render.disable_state(graphics.STATE_CULL_FACE)
	render.disable_state(graphics.STATE_BLEND)
	render.set_depth_mask(false)
	render.set_color_mask(true, true, true, true)
	draw("edges", state.edges, "color")
	draw("weights", state.weights, "edges", "lookup")
	draw("blend", render.RENDER_TARGET_DEFAULT, "color", "weights")
	state.produced = context.frame
end

function M.get_debug_source(context, id)
	if id == "aa.motion" or id == "aa.motion_dilated" then
		if not state.temporal then return nil, state.fallback or "select TAA to see motion vectors" end
		return taa.get_motion_source(context, id == "aa.motion_dilated")
	end
	if not state.produced or state.produced ~= context.frame then return nil, state.reason or "SMAA did not run" end
	local key = id == "aa.edges" and "edges" or id == "aa.weights" and "weights"
	if not key then return nil, "unknown AA view" end
	return { target = state[key], attachment = graphics.BUFFER_TYPE_COLOR0_BIT,
		width = state.width, height = state.height, mode = key }
end

function M.get_diagnostics()
	if state.temporal then
		local info = taa.diagnostics()
		info.reason = state.reason
		info.lookup_bytes = state.lookup and 160 * 80 * 4 or 0
		return info
	end
	local target_bytes = state.width * state.height * (state.depth and 16 or 12)
	local note = state.produced and ("SMAA 1x  |  %dx%d  |  %.1f MiB targets + 50 KiB lookup")
		:format(state.width, state.height, target_bytes / 1048576)
	return {
		enabled = state.method == "smaa" or state.method == "taa", available = state.produced ~= nil,
		reason = state.reason, fallback_reason = state.fallback,
		motion_vectors = false,
		debug_note = state.fallback and ("SMAA fallback: " .. state.fallback) or note,
		method = state.produced and "smaa" or "off", quality = state.quality or "high",
		width = state.width, height = state.height, target_bytes = target_bytes,
		lookup_bytes = state.lookup and 160 * 80 * 4 or 0,
	}
end

function M.finalize()
	taa.release()
	release_targets()
	if state.lookup then native.delete_lookup_texture(state.lookup) end
	state = { width = 0, height = 0 }
end

function M.build(graph)
	local temporal = graph:setting("antialiasing", "method") == "taa"
	local velocity = temporal and graph:setting("antialiasing", "motion_vectors") ~= false
	graph:hook("begin_frame", { optional = velocity and { "hdr.target", "motion.target" } or { "hdr.target" } })
	graph:hook("configure_scene", { optional = { "scene.target" }, writes = { "scene.projection" } })
	if temporal then
		graph:hook("resolve_scene", {
			reads = { "scene.color", "scene.depth" }, optional = velocity and { "scene.motion" } or {},
			accepts = function(name, context, preparing)
				if name ~= "scene.motion" then return true end
				if preparing then return taa.can_sample_motion(context) end
				return state.temporal and taa.wants_motion()
			end,
			writes = { "scene.resolved" },
		})
	end
	graph:hook("render_after_scene", { reads = { "scene.color" }, optional = { "display.color" } })
end

return M
