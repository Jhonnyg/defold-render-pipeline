-- One baked collection and its moving receivers. The engine LightBuffer drives both the surface
-- transfer solve and the direct lighting of the visible scene.
local config = require("drp.internal.config")
local native = require("drp.internal.native")
local volume = require("drp.features.gi.volume")
local reader = require("drp.features.gi.package")
local hybrid = require("drp.features.gi.hybrid")
local atlas = require("drp.features.gi.atlas")
local selection = require("drp.features.gi.selection")
local transfer_updates = require("drp.features.gi.transfer_updates")
local updates = require("drp.features.gi.probe_updates")
local quality = require("drp.features.gi.settings")
local MAX_PROXIES = require("drp.features.gi.config").max_proxies

local M = {
	name = "gi",
	label = "Surface GI",
	requirements = { "compute_shaders", "storage_buffers", "clustered_resources", "float_render_targets" },
}
local SUN_SIZE, SPOT_SIZE = 2048, 1024
local NO_EMISSION = vmath.vector4(0, 0, 0, 0)
local state = {}

function M.finalize()
	atlas.release()
	hybrid.release()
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
	-- Five material textures, occlusion, two shadow maps and the optional atlas.
	local probe_path = config.string("drp.gi_probe_path", "")
	local texture_count = probe_path == "" and 8 or 9
	assert(not limits.max_textures_per_stage or limits.max_textures_per_stage >= texture_count,
		"GI needs " .. texture_count .. " textures per shader stage")
	for _, key in ipairs({ "max_texture_size_2d", "max_framebuffer_width", "max_framebuffer_height" }) do
		assert(not limits[key] or limits[key] == 0 or limits[key] >= SUN_SIZE, "GI needs a 2048px shadow target")
	end
	state.probe_half = config.boolean("drp.gi_probe_half", true)
	local mode = config.string("drp.gi_updates", "auto")
	local cache = mode == "auto" or mode == "selective"
	local ok, data = pcall(reader.load, path, limits, probe_path,
		config.boolean("drp.gi_probe_selection", false), cache, mode == "selective")
	if not ok then
		if probe_path == "" then error(data, 0) end
		state.probe_error = tostring(data)
		print("DRP reflection probes unavailable: " .. state.probe_error)
		data = reader.load(path, limits, nil, false, cache, mode == "selective")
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

	local function sky_setting(key, fallback)
		local value = tonumber(config.string("drp.gi_reflection_sky_" .. key, ""))
		return value and value >= 0 and value < math.huge and value or fallback
	end
	state.probe_sky = vmath.vector4(sky_setting("red", 0), sky_setting("green", 0), sky_setting("blue", 0), 0)
	state.probe_sky_gain = sky_setting("gain", 1)
	state.probe_local = config.boolean("drp.gi_probe_local", true)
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
	for i = 0, quality.MAX_BOUNCES - 1 do state.iterations[i] = render.constant_buffer() end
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
local function prepare_denoise()
	local data = state.data
	local active = state.ready and state.enabled
	state.denoise = active
	state.previous_history, state.history = state.history, nil
	if not active then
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
	if state.denoise_error then state.denoise = false end
end

function M.begin_frame(context)
	local profile = context.profile and context.profile.settings or {}
	local settings = profile.lighting or {}
	local override = state.override or {}
	quality.apply(state, settings)
	state.emission_bounce = override.emission_bounce ~= false and settings.gi_emission_bounce ~= false
	state.reflection = override.reflect ~= false and settings.gi_reflect ~= false
	state.blocking = override.block ~= false and settings.gi_block ~= false
	state.strength = gain(settings.gi_strength)
	state.probe_emission = gain(override.probe_emission)
	state.gains = vmath.vector4(gain(override.base or settings.gi_base),
		gain(override.a or settings.gi_a), gain(override.b or settings.gi_b), state.count or 0)
	if state.cache and not state.pass then state.cache.valid = false end
	state.pass, state.update_reason = nil, nil
	state.ready = state.data and context.camera and profile.rendering and profile.rendering.path == "forward_plus"
	prepare_denoise()
	local view = context.debug and context.debug.view
	state.atlas = false
	if state.ready and context.viewport and state.use_atlas and state.specular and state.data.probe_depth
		and (not view or view == "none" or view == "gi.specular") then
		state.atlas = atlas.prepare(state.data)
	else
		atlas.release()
	end
	if state.updates and not state.atlas then updates.invalidate(state.updates) end
	state.half = false
	state.rough = state.atlas and not state.hybrid
	if state.rough and state.probe_half and not state.volume_models then
		state.half = hybrid.prepare(context, true, true)
	elseif state.ready and state.hybrid and not state.volume_models
		and (not view or view == "none" or view == "gi.specular") then
		-- Baked bounds cover static materials. Keep unclassified actors eligible.
		local trace = state.count > 0 or (state.waiting or 0) > 0 or not state.ssr_culling
			or hybrid.visible(context.camera, state.data.glossy_bounds)
		state.rough = state.atlas
		if trace then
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
	state.wide.gi_denoise = vmath.vector4(2, 0, 0, 0)
	state.wide.gi_poses = state.poses
	dispatch("denoise", groups, 1, state.wide)

	-- History belongs to the graph, so a camera move alone preserves it.
	local h, g = state.previous_history, state.gains
	local valid = h and h.isolate == isolate and h.bounces == state.bounces
		and h.emission == state.emission_bounce and h.base == g.x and h.a == g.y and h.b == g.z
	state.history = { isolate = isolate, bounces = state.bounces,
		emission = state.emission_bounce, base = g.x, a = g.y, b = g.z }
	state.resolve.gi_denoise = vmath.vector4(4, valid and 2 or 1, state.count, 0)
	state.resolve.gi_poses = state.poses
	dispatch("denoise", groups, 1, state.resolve)
end

local function solve(data, filter, pass, isolate, refresh)
	-- The diagnostic follows the normal transfer path, with just the
	-- emissive sources active and the three fixed light groups muted.
	state.compute.gi_refresh = vmath.vector4(refresh and 1 or 0, 0, 0, 0)
	local gains = isolate and vmath.vector4(0, 0, 0, state.count) or state.gains
	state.compute.gi_gains = gains
	state.compute.gi_transfer = vmath.vector4(state.emitter_limit, isolate and 1 or 0,
		state.emission_bounce and 1 or 0, state.bounces)
	state.compute.gi_poses = state.poses
	state.compute.gi_emission = state.emission
	if data.sites then volume.configure(state, pass) end
	dispatch_lit(data.directional and "volume_sources" or "sources", math.ceil(data.n / 128))
	-- Relight the probe atlas once, using the final outgoing surface radiance.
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
			dispatch("diffuse", math.min(32768, data.n), math.ceil(data.n / 32768))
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
		dispatch("filter", math.ceil(data.receivers / 64))
		if state.denoise then denoise(data, isolate) end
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
	if enabled and state.half and pass.constants.cluster_debug.x == 0 then
		pass.gi_hybrid = hybrid
		pass.gi_probe_half = not state.hybrid
		pass.gi_background = not pass.gi_probe_half and state.layers and hybrid.prepare_background()
		pass.gi_feather = not pass.gi_probe_half and state.layers
		pass.gi_rough = state.rough
	end
	local isolate = emission_view(context)
	local relight = enabled and data.probe_texels ~= nil
	local local_reflections = relight and data.probe_has_sky and state.probe_local
	-- Local reflections read the same filtered incoming light in Scene and Specular.
	local filter = (strength > 0 and (mode < 2 or isolate)) or local_reflections == true
	local sky = prepare_probes(pass, relight, local_reflections)
	local refresh = relight and state.updates.count > 0
	-- RPB1 selects a fixed lighting variant. Relightable probes use Z for emission gain.
	local probe_gain = state.gains.x + state.gains.y + state.gains.z > 0 and 1 or 0
	if relight then probe_gain = data.probe_emission and state.probe_emission or 0 end
	pass.constants.gi_gloss = vmath.vector4(enabled and 1 or 0, 1, probe_gain, 0)

	-- The generated collection omits fixed lights. Keep their direct term
	-- and both shadow maps even when the diffuse bounce is disabled.
	if state.cache then
		local reuse, reason, incremental = transfer_updates.plan(state.cache, state, filter, isolate, refresh, sky)
		state.update_reason = reason
		state.selective = state.selection_bytes ~= nil
		if state.selective and not state.built then
			selection.build(data, dispatch)
			state.built = true
		end
		state.compute.gi_update = vmath.vector4(reuse, state.selective and incremental and 1 or 0, 0, 0)
		dispatch("update", 1)
	end
	pass.gi_proxy_view = context.camera.view
	solve(data, filter, pass, isolate, refresh)
	pass.gi_filtered = filter
	pass.gi_diffuse_only = not state.specular
	if state.atlas and relight then
		if atlas.refresh(refresh, probe_gain) then pass.gi_atlas = atlas end
		atlas.attach(pass, state.rough and data.selection_offset)
		-- With no polished receivers, shading directly from the atlas
		-- avoids a full-size scene capture just to downsample reflections.
		pass.gi_atlas_only = state.rough and not pass.gi_hybrid
	elseif not pass.gi_diffuse_only then
		pass.constants.gi_depth_options = vmath.vector4(data.probe_depth and 3 or 0, 0, 0, 0)
		-- A valid texture must be bound even when the branch is disabled.
		pass.textures[#pass.textures + 1] = {
			sampler = "gi_atlas", target = state.sun, attachment = graphics.BUFFER_TYPE_COLOR0_BIT,
		}
	end
	pass.constants.gi_lookup = vmath.vector4(state.lookup_tag, data.rows, state.adaptive and 1 or 0, state.count)
	local reflect = state.reflection and not isolate
	if pass.gi_rough then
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
	pass.constants.gi_settings = vmath.vector4(strength, mode, 1, filter and 1 or 0)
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

M.get_properties = quality.properties

function M.get_debug_views()
	return {
		{ id = "gi.direct", label = "Direct only", kind = "scene", description = "Shadows and fixed lights without bounce." },
		{ id = "gi.indirect", label = "Indirect diffuse", kind = "scene", description = "Diffuse bounce after surface color and AO." },
		{ id = "gi.emitters", label = "Moving emitters", kind = "scene",
			description = "Moving emitters and the light they cast on the scene." },
		{ id = "gi.emission", label = "Emissive bounce", kind = "scene",
			description = "Only light from moving emitters reflected by the room, at 8x." },
		{ id = "gi.specular", label = "Reflections", kind = "scene",
			description = "Indirect specular before ambient occlusion." },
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
	local half_ssr = state.pass ~= nil and state.pass.gi_hybrid ~= nil and not state.pass.gi_probe_half
	local reflections = state.specular and (half_ssr and "hybrid" or "probes") or "off"
	local method = "Reflections " .. reflections
	if state.probe_error then method = "Probe load failed"
	elseif not data.probes then method = "No probes baked" end
	-- Count resident payloads once, including retained storage when a view
	-- bypasses shading. Depth attachments are estimated at 32 bits per pixel.
	local shadows = (state.sun and 8*SUN_SIZE^2 or 0) + (state.spot and 8*SPOT_SIZE^2 or 0)
	local mask = state.pass and state.pass.cluster_mask_bytes or 0
	local ssr, probes, faces = hybrid.target_bytes(false), hybrid.target_bytes(true), atlas.bytes()
	-- The shared proxy mask is already counted by clustered lighting.
	local total = (data.bytes or 0) + shadows + ssr + probes + faces
	local budget = quality.budget(state.profile)
	local note = ("%d bounces / %s\n%d/%d objects  %.0f/%d MiB%s"):format(
		state.enabled and state.bounces or 0, method, proxies, MAX_PROXIES,
		total / 1048576, budget / 1048576, total > budget and " over" or "")
	if waiting > 0 then note = note .. (" / %d waiting"):format(waiting) end
	return {
		debug_note = note, adaptive = state.adaptive, edge_hints = data.edge_hints,
		total_bytes = total, budget_bytes = budget, budget_exceeded = total > budget,
		shadow_bytes = shadows, probe_bytes = data.probe_bytes or 0, volume_bytes = data.volume_bytes or 0,
		available = state.pass ~= nil, reason = state.reason,
		specular = state.specular,
		enabled = state.enabled, filter = state.pass ~= nil and state.pass.gi_filtered == true, strength = state.strength,
		multiscale = state.denoise, temporal = state.denoise,
		denoise_error = state.denoise_error, denoise_bytes = data.buffers and data.buffers[12] and 32*data.receivers or 0,
		base = state.gains and state.gains.x, a = state.gains and state.gains.y, b = state.gains and state.gains.z,
		probe_emission = state.probe_emission,
		ssr_layers = state.pass ~= nil and state.pass.gi_background == true,
		ssr_feather = state.pass ~= nil and state.pass.gi_feather == true,
		half_ssr = half_ssr,
		half_rough = state.pass ~= nil and state.pass.gi_rough == true,
		rough_resolution = state.pass and state.pass.gi_rough and "half" or "off",
		atlas_only = state.pass ~= nil and state.pass.gi_atlas_only == true,
		diffuse_only = state.pass ~= nil and state.pass.gi_diffuse_only == true,
		selection_cells = data.selection_cells,
		profile = state.profile, reflections = reflections, probe_error = state.probe_error,
		updates = state.selection_bytes and "selective" or state.cache and "auto" or "always",
		update_reason = state.update_reason, selection_bytes = state.selection_bytes or 0,
		selection_error = state.selection_error, threshold = state.threshold,
		snapshot_bytes = data.snapshot_bytes or 0,
		probe_updates = state.updates and state.updates.mode,
		probes_refreshed = state.pass and state.updates.count or 0,
		half_ssr_reason = hybrid.reason,
		half_ssr_bytes = ssr,
		probe_pass_bytes = probes,
		probe_atlas_bytes = faces,
		probe_depth = data and data.probe_depth and 3 or 0,
		proxy_mask_bytes = mask,
		receiver_effect = state.pass and state.pass.gi_receiver_effect or "full",
		proxies = proxies, proxy_limit = MAX_PROXIES, waiting = waiting,
		bounces = state.bounces, emission_bounce = state.emission_bounce, reflect = state.reflection, block = state.blocking,
		volume_reason = state.volume_reason, volume_sites = data.sites, volume_directional = data.directional,
		patches = data.n, receivers = data.receivers, groups = data.groups, buffer_bytes = data.bytes, prebound = (state.lookup_tag or 0) ~= 0,
	}
end

function M.build(graph)
	graph:hook("begin_frame")
	graph:hook("render_before_scene", { writes = { "gi.indirect" } })
	graph:hook("configure_scene", { reads = { "gi.indirect" }, writes = { "gi.proxies" },
		optional = { "scene.target", "scene.projection" } })
	graph:hook("prepare_scene", { reads = { "gi.proxies" }, optional = { "scene.lighting" },
		writes = { "scene.gi" } })
end

return M
