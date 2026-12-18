-- One baked collection and its moving receivers. The engine LightBuffer drives both the surface
-- transfer solve and the direct lighting of the visible scene.
local config = require("drp.internal.config")
local native = require("drp.internal.native")
local volume = require("drp.features.gi.volume")
local reader = require("drp.features.gi.package")
local MAX_PROXIES = require("drp.features.gi.config").max_proxies

local M = {
	name = "gi",
	label = "Surface GI",
	requirements = { "compute_shaders", "storage_buffers", "clustered_resources", "float_render_targets" },
}
local SUN_SIZE, SPOT_SIZE = 2048, 1024
local MAX_EDGE = 127 / 32
local state = {}

function M.finalize()
	if state.data then reader.release(state.data) end
	if state.sun then render.delete_render_target(state.sun) end
	if state.spot then render.delete_render_target(state.spot) end
	state = {}
end

local function shadow_target(name, size)
	return assert(render.render_target(name, {
		[graphics.BUFFER_TYPE_COLOR0_BIT] = {
			format = graphics.TEXTURE_FORMAT_R32F, width = size, height = size,
			min_filter = graphics.TEXTURE_FILTER_NEAREST, mag_filter = graphics.TEXTURE_FILTER_NEAREST,
			u_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE, v_wrap = graphics.TEXTURE_WRAP_CLAMP_TO_EDGE,
			flags = render.TEXTURE_BIT,
		},
		[graphics.BUFFER_TYPE_DEPTH_BIT] = {
			format = graphics.TEXTURE_FORMAT_DEPTH, width = size, height = size,
		},
	}), "cannot create " .. name)
end

-- Draw commands keep their constants until execution. Give each projection its own buffer.
local function shadow_options(mode)
	local constants = render.constant_buffer()
	constants.gi_shadow_mode = vmath.vector4(mode, 0, 0, 0)
	return { constants = constants }
end

local function load(context, path)
	local renderer = config.string("bootstrap.render", "")
	assert(renderer ~= "/drp/clustered.renderc" and renderer ~= "/drp/clustered.render",
		"Surface GI needs /drp/surface_gi.renderc or /drp/drp.renderc")
	local caps = context.capabilities
	for _, name in ipairs(M.requirements) do
		local supported = caps.features[name]
		assert(supported ~= false and (not caps.strict or supported), "missing " .. name)
	end
	assert(native.is_available(), "native storage buffers unavailable")
	assert(graphics.TEXTURE_FORMAT_R32F, "GI needs a single-channel float render target")
	local limits = caps.limits or {}
	-- Five material textures, occlusion and two shadow maps.
	assert(not limits.max_textures_per_stage or limits.max_textures_per_stage >= 8,
		"GI needs eight textures per shader stage")
	for _, key in ipairs({ "max_texture_size_2d", "max_framebuffer_width", "max_framebuffer_height" }) do
		assert(not limits[key] or limits[key] == 0 or limits[key] >= SUN_SIZE, "GI needs a 2048px shadow target")
	end
	local data = reader.load(path, limits)
	state.data = data
	local volume_path = config.string("drp.gi_volume_path", "")
	if volume_path ~= "" and (renderer == "/drp/surface_gi.renderc" or renderer == "/drp/surface_gi.render") then
		state.volume_reason = "L1 volumes need /drp/drp.renderc"
		print("DRP GI volume unavailable: " .. state.volume_reason)
	elseif volume_path ~= "" then
		local ok, reason = pcall(volume.load, data, volume_path, limits)
		if ok then
			state.volume_models = config.boolean("drp.gi_volume_models", false)
		else
			-- A stale optional field must not disable the underlying surface GI.
			reader.release({ buffers = { [10] = data.buffers[10], [11] = data.buffers[11] } })
			data.buffers[10], data.buffers[11] = nil, nil
			state.volume_reason = tostring(reason)
			print("DRP GI volume unavailable: " .. state.volume_reason)
		end
	end
	state.sun = shadow_target("drp_gi_sun", SUN_SIZE)
	state.spot = shadow_target("drp_gi_spot", SPOT_SIZE)
	state.opaque = render.predicate({ "drp_cluster_opaque" })
	state.mask = render.predicate({ "drp_cluster_mask" })
	state.skinned = render.predicate({ "drp_gi_receiver_skinned" })
	state.count, state.poses, state.support = 0, {}, {}
	for i = 1, MAX_PROXIES do
		state.poses[2*i-1], state.poses[2*i] = vmath.vector4(), vmath.vector4()
		state.support[i] = vmath.vector4()
	end
	state.model = render.predicate({ "model" })
	state.identity = vmath.matrix4()
	local projection = vmath.matrix4()
	projection.m00, projection.m11, projection.m22 = data.shadow_scale, data.shadow_scale, data.shadow_scale
	state.shadow_projection = projection
	state.clear = {
		[graphics.BUFFER_TYPE_COLOR0_BIT] = vmath.vector4(1),
		[graphics.BUFFER_TYPE_DEPTH_BIT] = 1,
	}
	state.compute = render.constant_buffer()
	state.sun_options = shadow_options(0)
	state.spot_options = shadow_options(1)
	print(("DRP GI loaded %s, %d patches, %d groups, %d buffer bytes"):format(path, data.n, data.groups, data.bytes))
end

function M.initialize(context)
	M.finalize()
	local ok, err = pcall(load, context, config.string("drp.gi_path", ""))
	if not ok then
		M.finalize()
		state.reason = tostring(err)
		print("DRP GI unavailable: " .. state.reason)
	end
end

local function valid_actor(actor)
	local p, c = actor.sphere, actor.albedo
	-- Check the vector types and reject non-finite data before touching the GPU.
	if not (vmath.dot(p, p) < math.huge and vmath.dot(c, c) < math.huge) then return false end
	local owner = actor.owner == nil and 1 or actor.owner
	local reach = actor.reach == nil and 2*p.w or actor.reach
	local weight = actor.weight == nil and 1 or actor.weight
	return p.w > 0 and c.w ~= nil and c.x >= 0 and c.y >= 0 and c.z >= 0
		and (actor.skinned == nil or type(actor.skinned) == "boolean")
		and type(reach) == "number" and reach > 0 and reach < math.huge
		and type(weight) == "number" and weight > 0 and weight <= 1
		and type(owner) == "number" and owner == math.floor(owner) and owner > 0 and owner <= 16777216
end

local function set_proxies(actors, waiting)
	if type(actors) ~= "table" or #actors > MAX_PROXIES then return end
	-- Validate the whole pose before replacing any slots.
	for i = 1, #actors do
		local ok, valid = pcall(valid_actor, actors[i])
		if not ok or not valid then return end
	end
	for i, actor in ipairs(actors) do
		local color, owner = actor.albedo, actor.owner or -i
		local reach, weight = actor.reach or 2*actor.sphere.w, actor.weight or 1
		local inv = 1 / (reach * reach)
		-- Negative scores mark skin-only receivers. The radius still controls blocking.
		local score = (actor.skinned and -inv or inv) / weight
		state.poses[2*i-1] = actor.sphere
		state.poses[2*i] = vmath.vector4(color.x, color.y, color.z, owner)
		state.support[i] = vmath.vector4(inv, weight, score, owner)
	end
	state.count = #actors
	state.waiting = type(waiting) == "number" and waiting >= 0 and waiting < math.huge and math.floor(waiting) or 0
end

-- Both messages replace their entire previous value, including on unload.
function M.on_message(_, id, message)
	if id == hash("gi_proxies") and state.data then
		set_proxies(message.actors, message.waiting)
	elseif id == hash("gi_lighting") then
		state.override = message
	elseif id == hash("gi_volume_mode") and state.data and state.data.sites then
		-- 1 = proxies only, 2 = nearest visible patch, 3 = interpolated L1.
		local mode = message.mode
		if mode == 1 or mode == 2 or mode == 3 then state.volume_mode = mode end
	end
end

local function gain(value)
	return math.max(0, math.min(8, tonumber(value) or 1))
end

function M.begin_frame(context)
	local profile = context.profile and context.profile.settings or {}
	local settings = profile.lighting or {}
	local override = state.override or {}
	state.enabled = settings.gi_enabled ~= false
	state.surface = settings.gi_surface ~= false
	state.edge_limit = settings.gi_edge_limit or 1
	state.adaptive = state.surface and settings.gi_adaptive == true and state.edge_limit > 0
		and state.data ~= nil and state.data.edge_hints
	state.filter = state.surface and settings.gi_filter == true
	state.reflection = override.reflect ~= false and settings.gi_reflect ~= false
	state.blocking = override.block ~= false and settings.gi_block ~= false
	state.strength = gain(settings.gi_strength)
	state.gains = vmath.vector4(gain(override.base or settings.gi_base),
		gain(override.a or settings.gi_a), gain(override.b or settings.gi_b), state.count or 0)
	state.pass = nil
	state.ready = state.data and context.camera and profile.rendering and profile.rendering.path == "forward_plus"
end

local function draw_shadow(target, size, options)
	render.set_render_target(target)
	render.set_viewport(0, 0, size, size)
	render.set_color_mask(true, true, true, true)
	render.set_depth_mask(true)
	render.enable_state(graphics.STATE_DEPTH_TEST)
	render.set_depth_func(graphics.COMPARE_FUNC_LEQUAL)
	render.disable_state(graphics.STATE_STENCIL_TEST)
	render.disable_state(graphics.STATE_BLEND)
	render.disable_state(graphics.STATE_CULL_FACE)
	render.clear(state.clear)
	render.enable_material("drp_gi_depth_opaque")
	render.draw(state.opaque, options)
	render.draw(state.model, options)
	render.enable_material("drp_gi_depth_mask")
	render.draw(state.mask, options)
	render.enable_material("drp_gi_depth_skinned")
	render.draw(state.skinned, options)
	render.disable_material()
	render.set_render_target(render.RENDER_TARGET_DEFAULT)
end

function M.render_before_scene()
	if not state.ready then return end
	for slot, handle in pairs(state.data.buffers) do
		native.bind_storage_buffer(handle, 2, slot)
	end
	render.set_camera()
	render.set_view(state.identity)
	render.set_projection(state.shadow_projection)
	draw_shadow(state.sun, SUN_SIZE, state.sun_options)
	draw_shadow(state.spot, SPOT_SIZE, state.spot_options)
end

function M.configure_scene(_, pass)
	-- The GI scene already draws two shadow maps. Assigning lights across
	-- the full grid saves another geometry pass with per-fragment atomics.
	if state.ready then pass.skip_cluster_depth = true end
end

local function dispatch(id, x, y)
	render.set_compute("drp_gi_" .. id)
	render.dispatch_compute(x, y or 1, 1, { constants = state.compute })
end

local function dispatch_lit(id, x, y)
	render.enable_texture("gi_shadow", state.sun, graphics.BUFFER_TYPE_COLOR0_BIT)
	render.enable_texture("gi_spot_shadow", state.spot, graphics.BUFFER_TYPE_COLOR0_BIT)
	dispatch(id, x, y)
	render.disable_texture("gi_spot_shadow")
	render.disable_texture("gi_shadow")
end

local function solve(data, filter, pass)
	state.compute.gi_gains = state.gains
	if data.sites then volume.configure(state, pass) end
	dispatch_lit(data.directional and "volume_sources" or "sources", math.ceil(data.n / 128))
	dispatch("groups", math.ceil(data.groups / 64))
	-- One workgroup per patch, split large graphs across two dimensions.
	dispatch("gather", math.min(32768, data.n), math.ceil(data.n / 32768))
	-- The filter reuses the outgoing radiance needed for projection.
	if data.sites then volume.prepare(state, pass, dispatch) end
	if state.count > 0 then
		-- Compact reachable, lit patches once for all six directions of every proxy.
		state.compute.gi_poses = state.poses
		state.compute.gi_support = state.support
		dispatch("compact", math.ceil(data.n / 128))
		dispatch_lit("actors", state.count, 6)
	end
	if filter then dispatch("filter", math.ceil(data.n / 64)) end
	render.set_compute()
end

function M.prepare_scene(context, pass)
	if not state.ready or pass.lighting_path ~= "clustered" then return end
	local data = state.data
	local view = context.debug and context.debug.view
	local mode = view == "gi.indirect" and 1 or view == "gi.coverage" and 2 or view == "gi.receivers" and 3 or 0
	local strength = state.enabled and view ~= "gi.direct" and state.strength or 0
	local filter = state.filter and strength > 0 and mode < 2

	-- The generated collection omits fixed lights. Keep their direct term
	-- and both shadow maps even when the diffuse bounce is disabled.
	solve(data, filter, pass)
	pass.gi_adaptive = state.adaptive
	pass.constants.gi_lookup = vmath.vector4(data.binding_tag, data.rows, state.adaptive and state.edge_limit or 0, state.count)
	pass.constants.gi_motion = vmath.vector4(state.count, state.reflection and 1 or 0, state.blocking and 1 or 0, 0)
	pass.constants.gi_settings = vmath.vector4(strength, mode, state.surface and 1 or 0, filter and 1 or 0)
	pass.textures[#pass.textures + 1] = {
		sampler = "gi_shadow", target = state.sun, attachment = graphics.BUFFER_TYPE_COLOR0_BIT,
	}
	pass.textures[#pass.textures + 1] = {
		sampler = "gi_spot_shadow", target = state.spot, attachment = graphics.BUFFER_TYPE_COLOR0_BIT,
	}
	for slot = 6, 8, 2 do
		pass.storage_buffers[#pass.storage_buffers + 1] = { handle = data.buffers[slot], set = 2, binding = slot }
	end
	pass.surface_gi = true
	state.pass = pass
end

local function gain_control(id, label)
	local key = "gi_" .. id
	return {
		id = id, type = "number", path = "lighting." .. key, diagnostic_key = id,
		default = gain(config.string("drp." .. key, "1")), limits = { min = 0, max = 8 },
		ui = { label = label, min = 0, max = 8, step = 0.1 },
	}
end

function M.get_properties()
	return {
		{ id = "enabled", type = "boolean", path = "lighting.gi_enabled", diagnostic_key = "enabled",
			default = config.boolean("drp.gi_enabled", true), ui = { label = "Diffuse bounce" } },
		{ id = "surface", type = "boolean", path = "lighting.gi_surface", diagnostic_key = "surface",
			default = config.boolean("drp.gi_surface", true), ui = { label = "Surface receivers" } },
		{ id = "adaptive", type = "boolean", path = "lighting.gi_adaptive", diagnostic_key = "adaptive",
			default = config.boolean("drp.gi_adaptive", false), ui = { label = "Adaptive receivers" } },
		{ id = "edge_limit", type = "number", path = "lighting.gi_edge_limit", diagnostic_key = "edge_limit",
			default = math.min(MAX_EDGE, gain(config.string("drp.gi_edge_limit", "1"))),
			limits = { min = 0, max = MAX_EDGE },
			ui = { label = "Max edge (cells)", min = 0, max = MAX_EDGE, step = 1/32 } },
		{ id = "filter", type = "boolean", path = "lighting.gi_filter", diagnostic_key = "filter",
			default = config.boolean("drp.gi_filter", false), ui = { label = "Smooth patches" } },
		{ id = "reflect", type = "boolean", path = "lighting.gi_reflect", diagnostic_key = "reflect",
			default = config.boolean("drp.gi_reflect", true), ui = { label = "Moving object bounce" } },
		{ id = "block", type = "boolean", path = "lighting.gi_block", diagnostic_key = "block",
			default = config.boolean("drp.gi_block", true), ui = { label = "Moving object occlusion" } },
		gain_control("strength", "Bounce strength"),
		gain_control("base", "Sky and fixed"),
		gain_control("a", "Group A"),
		gain_control("b", "Group B"),
	}
end

function M.get_debug_views()
	return {
		{ id = "gi.direct", label = "Direct only", kind = "scene", description = "Shadows and fixed lights without bounce." },
		{ id = "gi.indirect", label = "Indirect diffuse", kind = "scene", description = "Diffuse bounce after surface color and AO." },
		{ id = "gi.receivers", label = "GI receivers", kind = "scene",
			description = "Green patches, yellow adaptive, blue fallback, red unbound." },
		{ id = "gi.coverage", label = "GI bindings", kind = "scene", description = "Green marks bound vertices. Pink marks misses." },
	}
end

function M.get_debug_source(context)
	if not state.pass or not state.pass.rendered then
		return nil, state.reason or "Surface GI needs a clustered scene"
	end
	return { kind = "scene", width = context.viewport.width, height = context.viewport.height }
end

function M.get_diagnostics()
	local data = state.data or {}
	local proxies, waiting = state.count or 0, state.waiting or 0
	local note = ("GI proxies %d/%d  |  %d models waiting"):format(proxies, MAX_PROXIES, waiting)
	return {
		debug_note = note, adaptive = state.adaptive, edge_limit = state.edge_limit, edge_hints = data.edge_hints,
		available = state.pass ~= nil, reason = state.reason,
		enabled = state.enabled, surface = state.surface, filter = state.filter, strength = state.strength,
		base = state.gains and state.gains.x, a = state.gains and state.gains.y, b = state.gains and state.gains.z,
		proxies = proxies, proxy_limit = MAX_PROXIES, waiting = waiting,
		reflect = state.reflection, block = state.blocking,
		volume_reason = state.volume_reason, volume_sites = data.sites, volume_directional = data.directional,
		patches = data.n, groups = data.groups, buffer_bytes = data.bytes, prebound = (data.binding_tag or 0) > 0,
	}
end

return M
