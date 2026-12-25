-- One baked collection and its moving receivers. The engine LightBuffer drives both the surface
-- transfer solve and the direct lighting of the visible scene.
local config = require("drp.internal.config")
local native = require("drp.internal.native")
local volume = require("drp.features.gi.volume")
local reader = require("drp.features.gi.package")
local screen = require("drp.features.gi.screen")
local hybrid = require("drp.features.gi.hybrid")
local atlas = require("drp.features.gi.atlas")
local selection = require("drp.features.gi.selection")
local transfer_updates = require("drp.features.gi.transfer_updates")
local updates = require("drp.features.gi.probe_updates")
local SSR, HYBRID, HALF = 7, 8, 9
local MAX_PROXIES = require("drp.features.gi.config").max_proxies

local M = {
	name = "gi",
	label = "Surface GI",
	requirements = { "compute_shaders", "storage_buffers", "clustered_resources", "float_render_targets" },
}
local SUN_SIZE, SPOT_SIZE = 2048, 1024
local MAX_EDGE = 127 / 32
local MAX_BOUNCES = 4

-- Independent of the renderer's quality level. Only opt-in projects use
-- these defaults. Probe resolution and placement belong to the bake.
local profiles = {
	standard = { bounces = 2, reconstruction = 5, layers = false },
	high = { bounces = 4, reconstruction = HALF, layers = false },
	ultra = { bounces = 4, reconstruction = HALF, layers = true },
}

local function gi_profile()
	local name = config.string("drp.gi_profile", ""):lower()
	return profiles[name], name
end

local function bounce_count(value)
	return math.min(MAX_BOUNCES, math.max(1, math.floor((tonumber(value) or 1) + 0.5)))
end
local NO_EMISSION = vmath.vector4(0, 0, 0, 0)
local state = {}

function M.finalize()
	atlas.release()
	hybrid.release()
	screen.release()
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
	-- Five material textures, occlusion, two shadow maps and two screen-space reflection textures.
	assert(not limits.max_textures_per_stage or limits.max_textures_per_stage >= 10,
		"GI needs ten textures per shader stage")
	for _, key in ipairs({ "max_texture_size_2d", "max_framebuffer_width", "max_framebuffer_height" }) do
		assert(not limits[key] or limits[key] == 0 or limits[key] >= SUN_SIZE, "GI needs a 2048px shadow target")
	end
	local probe_path = config.string("drp.gi_probe_path", "")
	local defer_scratch = not config.boolean("drp.gi_specular", false)
	local profile, name = gi_profile()
	state.profile = profile and name or "custom"
	state.probe_half = config.boolean("drp.gi_probe_half", true)
	local mode = config.string("drp.gi_updates", profile and "auto" or "always")
	local cache = mode == "auto" or mode == "selective"
	local ok, data = pcall(reader.load, path, limits, probe_path, defer_scratch,
		config.boolean("drp.gi_probe_selection", false), cache, mode == "selective")
	if not ok then
		if probe_path == "" then error(data, 0) end
		print("DRP reflection probes unavailable: " .. tostring(data))
		data = reader.load(path, limits, nil, defer_scratch, false, cache, mode == "selective")
	end
	state.data = data
	-- Positive tags identify legacy packages with no spatial table. DBR1
	-- uses a negative seed only on packages that also support spatial lookup.
	state.lookup_tag = data.binding_tag
	if data.binding_tag == 0 and config.boolean("drp.gi_prebind", false) then
		state.lookup_tag = -(1 + data.bake_tag % 8388608)
	end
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

	state.spec_gain = tonumber(config.string("drp.gi_specular_gain", "16")) or 16
	local function sky_setting(key, fallback)
		local value = tonumber(config.string("drp.gi_reflection_sky_" .. key, ""))
		return value and value >= 0 and value < math.huge and value or fallback
	end
	state.probe_sky = vmath.vector4(sky_setting("red", 0), sky_setting("green", 0), sky_setting("blue", 0), 0)
	state.probe_sky_gain = sky_setting("gain", 1)
	state.probe_local = config.boolean("drp.gi_probe_local", true)
	if profile then
		state.ssr_layers = profile.layers
		state.ssr_feather = profile.layers
	else
		state.ssr_layers = config.boolean("drp.gi_ssr_layers", false)
		state.ssr_feather = config.boolean("drp.gi_ssr_feather", state.ssr_layers)
	end
	state.ssr_culling = config.boolean("drp.gi_ssr_culling", true)
	-- Automatic transfer reuse also guards relight.cp. Submit the full probe
	-- range because the CPU does not know which native lights changed.
	if data.snapshot_bytes then state.cache = transfer_updates.new() end
	if state.cache and mode == "selective" and not data.sites then
		state.threshold = selection.threshold(config.string("drp.gi_threshold", ""))
		state.selection_bytes, state.selection_error = selection.allocate(data, limits, state.threshold)
		if state.selection_error then print("DRP selective updates unavailable: " .. state.selection_error) end
	end
	state.updates = updates.new(state.cache and "always" or config.string("drp.gi_probe_updates", "always"))
	state.use_atlas = config.boolean("drp.gi_probe_atlas", true)
	local legacy = config.boolean("drp.gi_half_rough", false) and "half" or "off"
	local resolution = profile and "half" or config.string("drp.gi_rough_resolution", legacy)
	state.rough_resolution = (resolution == "half" or resolution == "quarter" or resolution == "adaptive")
		and resolution or "off"
	state.sun = shadow_target("drp_gi_sun", SUN_SIZE)
	state.spot = shadow_target("drp_gi_spot", SPOT_SIZE)
	state.opaque = render.predicate({ "drp_cluster_opaque" })
	state.moving = render.predicate({ "drp_cluster_moving" })
	state.mask = render.predicate({ "drp_cluster_mask" })
	state.skinned = render.predicate({ "drp_gi_receiver_skinned" })
	state.count, state.emitter_limit = 0, 0
	state.poses, state.support, state.emission = {}, {}, {}
	for i = 1, MAX_PROXIES do
		state.poses[2*i-1], state.poses[2*i] = vmath.vector4(), vmath.vector4()
		state.support[i] = vmath.vector4()
		state.emission[i] = NO_EMISSION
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
	state.emission_clear = {
		[graphics.BUFFER_TYPE_COLOR0_BIT] = vmath.vector4(0, 0, 0, 1),
		[graphics.BUFFER_TYPE_DEPTH_BIT] = 1,
		[graphics.BUFFER_TYPE_STENCIL_BIT] = 0,
	}
	state.compute = render.constant_buffer()
	-- Keep dispatch parameters separate even on engines that retain
	-- constant buffers by reference until the command list executes.
	state.iterations = {}
	for i = 0, MAX_BOUNCES - 1 do state.iterations[i] = render.constant_buffer() end
	state.iterations[0].gi_iteration = vmath.vector4(0, 0, 0, 0)
	state.sun_options = shadow_options(0)
	state.spot_options = shadow_options(1)
	if data.probe_texels then print("DRP relightable reflection texels: " .. data.probe_texels) end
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
	local e = actor.emission or NO_EMISSION
	if not (e.w ~= nil and vmath.dot(e, e) < math.huge and e.x >= 0 and e.y >= 0 and e.z >= 0) then return false end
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
	state.emitter_limit = 0
	for i, actor in ipairs(actors) do
		local color, owner = actor.albedo, actor.owner or -i
		local reach, weight = actor.reach or 2*actor.sphere.w, actor.weight or 1
		local inv = 1 / (reach * reach)
		-- Negative scores mark skin-only receivers. The radius still controls blocking.
		local score = (actor.skinned and -inv or inv) / weight
		state.poses[2*i-1] = actor.sphere
		state.poses[2*i] = vmath.vector4(color.x, color.y, color.z, owner)
		state.support[i] = vmath.vector4(inv, weight, score, owner)
		local e = actor.emission
		if e and (e.x > 0 or e.y > 0 or e.z > 0) then
			state.emitter_limit = i
			state.emission[i] = vmath.vector4(e.x*weight, e.y*weight, e.z*weight, 1)
		else
			state.emission[i] = NO_EMISSION
		end
	end
	state.count = #actors
	state.waiting = type(waiting) == "number" and waiting >= 0 and waiting < math.huge and math.floor(waiting) or 0
end

-- Proxy and lighting messages replace their entire previous value, including on unload.
function M.on_message(_, id, message)
	if id == hash("gi_proxies") and state.data then
		set_proxies(message.actors, message.waiting)
	elseif id == hash("gi_probe_dirty") and state.updates then
		updates.invalidate(state.updates, message.continuous == true)
		if state.cache then state.cache.valid = false end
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

-- One scratch vector and one persistent history vector per receiver.
-- This buffer must survive upgrades of the reflection scratch buffer.
local function prepare_denoise(settings)
	local data = state.data
	local active = state.ready and state.enabled and state.filter
	state.multiscale = active and settings.gi_multiscale == true
	state.temporal = active and settings.gi_temporal == true
	state.previous_history, state.history = state.history, nil
	if not (state.multiscale or state.temporal) then
		state.denoise_error = nil
		return
	end
	if not data.buffers[12] and not state.denoise_error then
		local bytes = 32 * data.receivers
		local ok, handle, reason = pcall(native.create_storage_buffer, bytes, native.BUFFER_USAGE_DYNAMIC_DRAW)
		if ok and handle then
			data.buffers[12] = handle
			data.bytes = data.bytes + bytes
			state.wide, state.resolve = render.constant_buffer(), render.constant_buffer()
		else
			state.denoise_error = tostring(ok and reason or handle)
			print("DRP patch filtering unavailable: " .. state.denoise_error)
		end
	end
	if state.denoise_error then state.multiscale, state.temporal = false, false end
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
	state.specular = state.surface and settings.gi_specular == true
	if state.specular and state.data and state.data.deferred_scratch then
		-- Allocate before binding any storage buffers. A failed upgrade
		-- leaves the diffuse scene usable and avoids retrying every draw.
		if not state.scratch_error then
			local ok, reason = reader.enable_reflections(state.data)
			if not ok then
				state.scratch_error = reason
				print("DRP reflection storage unavailable: " .. reason)
			end
		end
		state.specular = not state.scratch_error
	elseif not state.specular then
		state.scratch_error = nil
	end
	state.reconstruction = math.floor((settings.gi_reconstruction or 0) + 0.5)
	if (state.reconstruction == HALF or (state.reconstruction >= 3 and state.reconstruction < SSR))
		and not (state.data and state.data.probes) then state.reconstruction = 1 end
	state.roughness = settings.gi_roughness or 0
	state.ramp = settings.gi_ramp == true
	state.directions = settings.gi_directions ~= false and state.data ~= nil and state.data.directions == true
	state.filter = state.surface and settings.gi_filter == true
	state.adaptive_filter = settings.gi_adaptive_filter == true
	state.bounces = state.enabled and bounce_count(settings.gi_bounces) or 1
	state.emission_bounce = override.emission_bounce ~= false and settings.gi_emission_bounce ~= false
	state.reflection = override.reflect ~= false and settings.gi_reflect ~= false
	state.blocking = override.block ~= false and settings.gi_block ~= false
	state.strength = gain(settings.gi_strength)
	state.probe_emission = gain(override.probe_emission or settings.gi_probe_emission)
	state.probe_depth = math.floor((settings.gi_probe_depth or 3) + 0.5)
	state.gains = vmath.vector4(gain(override.base or settings.gi_base),
		gain(override.a or settings.gi_a), gain(override.b or settings.gi_b), state.count or 0)
	if state.cache and not state.pass then state.cache.valid = false end
	state.pass, state.update_reason = nil, nil
	state.ready = state.data and context.camera and profile.rendering and profile.rendering.path == "forward_plus"
	prepare_denoise(settings)
	local view = context.debug and context.debug.view
	state.atlas = false
	if state.ready and context.viewport and state.use_atlas and state.specular and state.data.probe_depth and state.probe_depth == 3
		and (state.reconstruction == 5 or state.reconstruction == HALF)
		and (not view or view == "none" or view == "gi.specular") then
		state.atlas = atlas.prepare(state.data)
	else
		atlas.release()
	end
	if state.updates and not state.atlas then updates.invalidate(state.updates) end
	state.half = false
	state.trace = false
	state.rough = state.reconstruction == 5 and state.atlas and state.profile == "standard"
	if state.reconstruction ~= SSR and state.reconstruction ~= HYBRID then screen.release() end
	if state.rough and state.probe_half and not state.volume_models then
		state.half = hybrid.prepare(context, true, true)
	elseif state.ready and state.specular and state.reconstruction == HALF and not state.volume_models
		and (not view or view == "none" or view == "gi.specular") then
		-- Baked bounds cover static materials. Keep runtime overrides and
		-- unclassified actors eligible for the polished screen trace.
		state.trace = (state.ramp or state.roughness < 0.5) and
			(state.ramp or state.roughness > 0 or state.count > 0 or (state.waiting or 0) > 0
			or not state.ssr_culling or hybrid.visible(context.camera, state.data.glossy_bounds))
		state.rough = state.rough_resolution ~= "off" and state.atlas
		if state.trace then
			state.half = hybrid.prepare(context, state.rough)
		else
			hybrid.release()
			hybrid.reason = "no glossy receivers in view"
		end
	else
		hybrid.release()
	end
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
	render.draw(state.moving, options)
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

local function emission_view(context)
	local view = context.debug and context.debug.view
	return view == "gi.emission" or view == "gi.emitters"
end

function M.configure_scene(context, pass)
	-- The GI scene already draws two shadow maps. Assigning lights across
	-- the full grid saves another geometry pass with per-fragment atomics.
	if state.ready then
		pass.skip_cluster_depth = true
		pass.request_cluster_masks = state.count > 0 and (state.reflection or state.blocking)
		if emission_view(context) then pass.clear = state.emission_clear end
	end
end

local function dispatch(id, x, y, constants)
	render.set_compute("drp_gi_" .. id)
	render.dispatch_compute(x, y or 1, 1, { constants = constants or state.compute })
end

local function dispatch_lit(id, x, y)
	render.enable_texture("gi_shadow", state.sun, graphics.BUFFER_TYPE_COLOR0_BIT)
	render.enable_texture("gi_spot_shadow", state.spot, graphics.BUFFER_TYPE_COLOR0_BIT)
	dispatch(id, x, y)
	render.disable_texture("gi_spot_shadow")
	render.disable_texture("gi_shadow")
end

local function prepare_probes(pass, relight, local_reflections)
	local reflected_sky
	if relight then
		-- An explicit daylight sky is already scaled. The authored fallback
		-- follows the baked base group, which contains static skylight.
		local daylight = pass.gi_daylight or (state.override and state.override.volume)
		local live = type(daylight) == "table" and daylight.sky
		local sky = live or state.probe_sky
		local scale = state.probe_sky_gain * (live and 1 or state.gains.x)
		reflected_sky = vmath.vector4(sky.x * scale, sky.y * scale, sky.z * scale, local_reflections and 1 or 0)
		state.compute.gi_probe_sky = reflected_sky
		pass.constants.gi_probe_sky = reflected_sky
	end
	updates.plan(state.updates, state, reflected_sky)
	return reflected_sky
end

local function denoise(data, isolate)
	local groups = math.ceil(data.receivers / 64)
	if state.multiscale then
		state.wide.gi_denoise = vmath.vector4(2, 0, 0, 0)
		state.wide.gi_poses = state.poses
		dispatch("denoise", groups, 1, state.wide)
	end
	local mode = 0
	if state.temporal then
		-- History belongs to the graph, not the camera. Only reuse it
		-- after a consecutive solve with the same lighting controls.
		local h, g = state.previous_history, state.gains
		local valid = h and h.isolate == isolate and h.bounces == state.bounces
			and h.multiscale == state.multiscale and h.adaptive == state.adaptive_filter
			and h.emission == state.emission_bounce and h.base == g.x and h.a == g.y and h.b == g.z
		mode = valid and 2 or 1
		state.history = { isolate = isolate, bounces = state.bounces, multiscale = state.multiscale,
			adaptive = state.adaptive_filter, emission = state.emission_bounce, base = g.x, a = g.y, b = g.z }
	end
	state.resolve.gi_denoise = vmath.vector4(state.multiscale and 4 or 0, mode, state.count, 0)
	state.resolve.gi_poses = state.poses
	dispatch("denoise", groups, 1, state.resolve)
end

local function solve(data, filter, pass, isolate, relight, eye)
	-- The diagnostic follows the normal transfer path, with just the
	-- emissive sources active and the three fixed light groups muted.
	state.compute.gi_eye = eye
	local gains = isolate and vmath.vector4(0, 0, 0, state.count) or state.gains
	state.compute.gi_gains = gains
	state.compute.gi_transfer = vmath.vector4(state.emitter_limit, isolate and 1 or 0,
		state.emission_bounce and 1 or 0, state.bounces)
	state.compute.gi_poses = state.poses
	state.compute.gi_emission = state.emission
	if data.sites then volume.configure(state, pass) end
	dispatch_lit(data.directional and "volume_sources" or "sources", math.ceil(data.n / 128))
	local refresh = relight and state.updates.count > 0
	-- Only the last gather needs view-dependent specular lobes. Rebuild
	-- the probe atlas once, using the final outgoing surface radiance.
	for step = 0, state.bounces - 1 do
		local params = state.iterations[step]
		if state.selective or step > 0 then
			params.gi_iteration = vmath.vector4(step, state.bounces, refresh and 1 or 0, state.threshold or 0)
		end
		local last = step + 1 == state.bounces
		if step > 0 then
			dispatch("rebounce", math.ceil(data.n / 128), 1, params)
		end
		if last and refresh then
			local first, count = state.updates.first, state.updates.count
			local offsets = data.polished_offsets
			local sharp = offsets and offsets[first] or 0
			local extra = offsets and offsets[first+count] - sharp or 0
			local texels = (data.probe_texels - (offsets and offsets[data.probes] or 0)) / data.probes
			local length = count * texels + extra
			state.compute.gi_probe_range = vmath.vector4(first*texels, length, count*texels, sharp)
			dispatch("relight", math.ceil(length / 64))
		end
		dispatch("groups", math.ceil(data.groups / 64), 1, params)
		-- One workgroup per patch, split large graphs across two dimensions.
		if state.selective then
			params.gi_gains = gains
			selection.gather(data, dispatch, params)
		else
			local shader = last and eye.w > 0 and "gather" or "diffuse"
			dispatch(shader, math.min(32768, data.n), math.ceil(data.n / 32768))
		end
	end
	-- The filter reuses the outgoing radiance needed for projection.
	if data.sites then volume.prepare(state, pass, dispatch) end
	if state.count > 0 then
		-- Compact reachable, lit patches once for all six directions of every proxy.
		state.compute.gi_support = state.support
		dispatch("compact", math.ceil(data.n / 128))
		dispatch_lit("actors", state.count, 6)
		if pass.cluster_mask_bytes then
			local grid = pass.constants.cluster_grid
			state.compute.gi_proxy_grid = vmath.vector4(grid.x, grid.y, grid.z, state.count)
			state.compute.gi_proxy_view = pass.gi_proxy_view
			dispatch("proxy_clusters", math.ceil(grid.x * grid.y / 64), grid.z)
			local z = pass.constants.cluster_z_params
			pass.constants.cluster_z_params = vmath.vector4(z.x, z.y, 1, z.w)
		end
	end
	if filter then
		state.compute.gi_filter_params = vmath.vector4(state.adaptive_filter and 1 or 0, 0, 0, 0)
		dispatch("filter", math.ceil(data.receivers / 64))
		if state.multiscale or state.temporal then denoise(data, isolate) end
	end
	render.set_compute()
end

local VIEW_MODES = {
	["gi.indirect"] = 1, ["gi.coverage"] = 2, ["gi.receivers"] = 3,
	["gi.specular"] = 4, ["gi.emission"] = 5, ["gi.emitters"] = 6, ["gi.prebound"] = 7,
}

function M.prepare_scene(context, pass)
	if not state.ready or pass.lighting_path ~= "clustered" then return end
	local data = state.data
	local view = context.debug and context.debug.view
	local mode = VIEW_MODES[view] or 0
	local strength = state.enabled and view ~= "gi.direct" and state.strength or 0
	local enabled = state.specular and (mode == 4 or (mode == 0 and view ~= "gi.direct"))
	-- Half-resolution SSR replaces confident hits over the local box layout.
	-- Keep the same probes on failure or when the screen pass is bypassed.
	local method_id = state.reconstruction == HALF and 5 or state.reconstruction
	if enabled and state.half and pass.constants.cluster_debug.x == 0 then
		pass.gi_hybrid = hybrid
		pass.gi_probe_half = state.reconstruction == 5
		pass.gi_background = not pass.gi_probe_half and state.ssr_layers and hybrid.prepare_background()
		pass.gi_feather = state.ssr_feather
		pass.gi_rough_resolution = state.rough and state.rough_resolution or nil
	end
	local use_screen = enabled and method_id >= SSR and screen.prepare(context, pass)
	if not use_screen and method_id >= SSR then method_id = 1 end
	local probes = enabled and method_id >= 3 and method_id < SSR
	local links = enabled and not probes and method_id ~= SSR
	-- Hybrid uses the normal-aware three-level shader for missing reflections.
	local reconstruction = method_id == HYBRID and 1 or method_id
	local isolate = emission_view(context)
	local eye = links and vmath.inv(context.camera.view).c3
	local relight = probes and data.probe_texels
	local local_reflections = relight and data.probe_has_sky and state.probe_local
		and (method_id == 4 or method_id == 5)
	-- Local reflections read the same filtered incoming light in Scene and Specular.
	local filter = state.filter and ((strength > 0 and (mode < 2 or isolate)) or links or local_reflections)
	-- W < 0 selects per-patch outgoing radiance instead of patch centers.
	local sky = prepare_probes(pass, relight, local_reflections)
	local refresh = relight and state.updates.count > 0
	local source = state.directions and 2 or 1
	local compute_eye = eye and vmath.vector4(eye.x, eye.y, eye.z, source) or vmath.vector4(0, 0, 0, refresh and -1 or 0)
	-- RPB1 selects a fixed lighting variant. Relightable probes use Z for emission gain.
	local probe_gain = state.gains.x + state.gains.y + state.gains.z > 0 and 1 or 0
	if relight then probe_gain = data.probe_emission and state.probe_emission or 0 end
	local method = probes and reconstruction or (links and 1 or 0)
	pass.constants.gi_gloss = vmath.vector4(method, state.spec_gain, probes and probe_gain or reconstruction,
		state.ramp and -1 or state.roughness)
	pass.constants.gi_vertex_gloss = vmath.vector4(links and source or 0, 0, reconstruction, 0)
	pass.constants.gi_vertex_gains = state.gains

	-- The generated collection omits fixed lights. Keep their direct term
	-- and both shadow maps even when the diffuse bounce is disabled.
	if state.cache then
		local reuse, reason, incremental = transfer_updates.plan(state.cache, state, filter, isolate, compute_eye, sky)
		state.update_reason = reason
		state.selective = state.selection_bytes and compute_eye.w <= 0
		if state.selective and not state.built then
			selection.build(data, dispatch)
			state.built = true
		end
		state.compute.gi_update = vmath.vector4(reuse, state.selective and incremental and 1 or 0, 0, 0)
		dispatch("update", 1)
	end
	pass.gi_proxy_view = context.camera.view
	solve(data, filter, pass, isolate, relight, compute_eye)
	pass.gi_adaptive = state.adaptive
	-- The probe vertex layout also handles edge_limit == 0. Keep the
	-- separate volume shaders and avoid binding any reflection samplers.
	pass.gi_diffuse_only = not state.specular and not data.sites
	pass.gi_probe_receiver = pass.gi_diffuse_only or (method_id >= 3 and method_id < SSR)
	if state.atlas and relight then
		if atlas.refresh(refresh, probe_gain) then pass.gi_atlas = atlas end
		if not pass.gi_diffuse_only then atlas.attach(pass, state.rough and data.selection_offset) end
		-- With no polished receivers, shading directly from the atlas
		-- avoids a full-size scene capture just to downsample reflections.
		pass.gi_atlas_only = state.rough and not pass.gi_hybrid and not pass.gi_diffuse_only
	elseif pass.gi_probe_receiver and not pass.gi_diffuse_only then
		pass.constants.gi_depth_options = vmath.vector4(data.probe_depth and state.probe_depth or 0, 0, 0, 0)
		-- A valid texture must be bound even when the branch is disabled.
		pass.textures[#pass.textures + 1] = {
			sampler = "gi_atlas", target = state.sun, attachment = graphics.BUFFER_TYPE_COLOR0_BIT,
		}
	end
	pass.constants.gi_lookup = vmath.vector4(state.lookup_tag, data.rows, state.adaptive and state.edge_limit or 0, state.count)
	local reflect = state.reflection and not isolate
	if pass.gi_rough_resolution then
		if state.count == 0 or (not reflect and not state.blocking) then
			pass.gi_receiver_effect = "local"
		elseif not reflect then
			pass.gi_receiver_effect = "block"
		elseif not state.blocking then
			pass.gi_receiver_effect = "bounce"
		end
	end
	pass.constants.gi_motion = vmath.vector4(state.count, reflect and 1 or 0,
		state.blocking and 1 or 0, state.emitter_limit)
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
	pass.constants.gi_screen = vmath.vector4(0)
	if use_screen then
		screen.attach(context, pass, method_id == HYBRID)
	end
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
	local profile = gi_profile()
	local reconstruction = profile and profile.reconstruction
		or math.max(0, math.min(HALF, tonumber(config.string("drp.gi_reconstruction", "0")) or 0))
	return {
		{ id = "enabled", type = "boolean", path = "lighting.gi_enabled", diagnostic_key = "enabled",
			default = config.boolean("drp.gi_enabled", true), ui = { label = "Diffuse bounce" } },
		{ id = "bounces", type = "number", path = "lighting.gi_bounces", diagnostic_key = "bounces",
			default = profile and profile.bounces or bounce_count(config.string("drp.gi_bounces", "1")), limits = { min = 1, max = MAX_BOUNCES },
			ui = { label = "Diffuse bounces", min = 1, max = MAX_BOUNCES, step = 1 } },
		{ id = "surface", type = "boolean", path = "lighting.gi_surface", diagnostic_key = "surface",
			default = config.boolean("drp.gi_surface", true), ui = { label = "Surface receivers" } },
		{ id = "specular", type = "boolean", path = "lighting.gi_specular", diagnostic_key = "specular",
			default = config.boolean("drp.gi_specular", false), ui = { label = "Rough reflections" } },
		{ id = "directions", type = "boolean", path = "lighting.gi_directions", diagnostic_key = "directions",
			default = config.boolean("drp.gi_directions", true), ui = { label = "Baked directions" } },
		{ id = "reconstruction", type = "number", path = "lighting.gi_reconstruction", diagnostic_key = "reconstruction",
			default = reconstruction,
			limits = { min = 0, max = HALF },
			ui = { label = "Reflection mode", min = 0, max = HALF, step = 1 } },
		{ id = "roughness", type = "number", path = "lighting.gi_roughness", diagnostic_key = "roughness",
			default = math.max(0, math.min(1, tonumber(config.string("drp.gi_roughness", "0")) or 0)),
			limits = { min = 0, max = 1 },
			ui = { label = "Roughness (0 = auto)", min = 0, max = 1, step = 0.01 } },
		{ id = "ramp", type = "boolean", path = "lighting.gi_ramp", diagnostic_key = "ramp",
			default = config.boolean("drp.gi_ramp", false), ui = { label = "Test roughness ramp" } },
		{ id = "adaptive", type = "boolean", path = "lighting.gi_adaptive", diagnostic_key = "adaptive",
			default = config.boolean("drp.gi_adaptive", profile ~= nil), ui = { label = "Adaptive receivers" } },
		{ id = "edge_limit", type = "number", path = "lighting.gi_edge_limit", diagnostic_key = "edge_limit",
			default = math.min(MAX_EDGE, gain(config.string("drp.gi_edge_limit", "1"))),
			limits = { min = 0, max = MAX_EDGE },
			ui = { label = "Max edge (cells)", min = 0, max = MAX_EDGE, step = 1/32 } },
		{ id = "filter", type = "boolean", path = "lighting.gi_filter", diagnostic_key = "filter",
			default = config.boolean("drp.gi_filter", profile ~= nil), ui = { label = "Smooth patches" } },
		{ id = "adaptive_filter", type = "boolean", path = "lighting.gi_adaptive_filter", diagnostic_key = "adaptive_filter",
			default = config.boolean("drp.gi_adaptive_filter", profile ~= nil), ui = { label = "Adaptive smoothing" } },
		{ id = "multiscale", type = "boolean", path = "lighting.gi_multiscale", diagnostic_key = "multiscale",
			default = config.boolean("drp.gi_multiscale", profile ~= nil), ui = { label = "Multi-scale smoothing" } },
		{ id = "temporal", type = "boolean", path = "lighting.gi_temporal", diagnostic_key = "temporal",
			default = config.boolean("drp.gi_temporal", profile ~= nil), ui = { label = "Patch history" } },
		{ id = "emission_bounce", type = "boolean", path = "lighting.gi_emission_bounce", diagnostic_key = "emission_bounce",
			default = config.boolean("drp.gi_emission_bounce", true), ui = { label = "Emissive bounce" } },
		{ id = "reflect", type = "boolean", path = "lighting.gi_reflect", diagnostic_key = "reflect",
			default = config.boolean("drp.gi_reflect", true), ui = { label = "Moving object bounce" } },
		{ id = "block", type = "boolean", path = "lighting.gi_block", diagnostic_key = "block",
			default = config.boolean("drp.gi_block", true), ui = { label = "Moving object occlusion" } },
		gain_control("strength", "Bounce strength"),
		gain_control("probe_emission", "Reflected emission"),
		{ id = "probe_depth", type = "number", path = "lighting.gi_probe_depth", diagnostic_key = "probe_depth",
			default = math.max(0, math.min(3, tonumber(config.string("drp.gi_probe_depth", "3")) or 0)),
			limits = { min = 0, max = 3 }, ui = { label = "Probe depth mode", min = 0, max = 3, step = 1 } },
		gain_control("base", "Sky and fixed"),
		gain_control("a", "Group A"),
		gain_control("b", "Group B"),
	}
end

function M.get_debug_views()
	return {
		{ id = "gi.direct", label = "Direct only", kind = "scene", description = "Shadows and fixed lights without bounce." },
		{ id = "gi.indirect", label = "Indirect diffuse", kind = "scene", description = "Diffuse bounce after surface color and AO." },
		{ id = "gi.emitters", label = "Moving emitters", kind = "scene",
			description = "Moving emitters and the light they cast on the scene." },
		{ id = "gi.emission", label = "Emissive bounce", kind = "scene",
			description = "Only light from moving emitters reflected by the room, at 8x." },
		{ id = "gi.specular", label = "Rough reflections", kind = "scene",
			description = "Indirect specular before AO, displayed at 16x." },
		{ id = "gi.receivers", label = "GI receivers", kind = "scene",
			description = "Green patches, yellow adaptive, blue fallback, red unbound." },
		{ id = "gi.prebound", label = "GI lookup", kind = "scene",
			description = "Green prebound, blue spatial, pink no surface row. Sampled per triangle." },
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
	if state.specular then
		local modes = { "Three levels", "Normal correction", "Eight lobes", "Local cubes",
			"Room boxes", "Local boxes", "Room cubes", "SSR", "Hybrid", "Half SSR" }
		local suffix = state.directions and " · rays" or " · centers"
		if state.reconstruction == HALF then
			suffix = state.pass and state.pass.gi_hybrid and " + probes" or " · probes only"
		elseif state.reconstruction >= SSR then
			suffix = screen.reason or ""
		elseif state.reconstruction >= 3 then
			suffix = data.probe_texels and " · relightable" or " · baked"
		end
		note = modes[state.reconstruction+1] .. suffix .. "  |  " .. note
	end
	return {
		reconstruction = state.reconstruction, directions = state.directions, debug_note = note, adaptive = state.adaptive, edge_limit = state.edge_limit, edge_hints = data.edge_hints,
		available = state.pass ~= nil, reason = state.reason,
		specular = state.specular, ramp = state.ramp, roughness = state.roughness,
		enabled = state.enabled, surface = state.surface, filter = state.filter, strength = state.strength,
		adaptive_filter = state.adaptive_filter, multiscale = state.multiscale, temporal = state.temporal,
		denoise_error = state.denoise_error, denoise_bytes = data.buffers and data.buffers[12] and 32*data.receivers or 0,
		base = state.gains and state.gains.x, a = state.gains and state.gains.y, b = state.gains and state.gains.z,
		probe_emission = state.probe_emission,
		ssr_layers = state.pass ~= nil and state.pass.gi_background == true,
		ssr_feather = state.pass ~= nil and state.pass.gi_feather == true,
		half_ssr = state.pass ~= nil and state.pass.gi_hybrid ~= nil and not state.pass.gi_probe_half,
		half_rough = state.pass ~= nil and state.pass.gi_rough_resolution == "half",
		rough_resolution = state.pass and state.pass.gi_rough_resolution or "off",
		atlas_only = state.pass ~= nil and state.pass.gi_atlas_only == true,
		diffuse_only = state.pass ~= nil and state.pass.gi_diffuse_only == true,
		reflection_storage_error = state.scratch_error,
		selection_cells = data.selection_cells,
		profile = state.profile,
		updates = state.selection_bytes and "selective" or state.cache and "auto" or "always",
		update_reason = state.update_reason, selection_bytes = state.selection_bytes or 0,
		selection_error = state.selection_error, threshold = state.threshold,
		snapshot_bytes = data.snapshot_bytes or 0,
		probe_updates = state.updates and state.updates.mode,
		probes_refreshed = state.pass and state.updates.count or 0,
		half_ssr_reason = hybrid.reason,
		half_ssr_bytes = hybrid.target_bytes(false),
		probe_pass_bytes = hybrid.target_bytes(true),
		probe_atlas_bytes = atlas.bytes(),
		probe_depth = data and data.probe_depth and state.probe_depth or 0,
		proxy_mask_bytes = state.pass and state.pass.cluster_mask_bytes or 0,
		receiver_effect = state.pass and state.pass.gi_receiver_effect or "full",
		proxies = proxies, proxy_limit = MAX_PROXIES, waiting = waiting,
		bounces = state.bounces, emission_bounce = state.emission_bounce, reflect = state.reflection, block = state.blocking,
		volume_reason = state.volume_reason, volume_sites = data.sites, volume_directional = data.directional,
		patches = data.n, receivers = data.receivers, groups = data.groups, buffer_bytes = data.bytes, prebound = (state.lookup_tag or 0) ~= 0,
	}
end

return M
