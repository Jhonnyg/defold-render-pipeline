local contacts = require("drp.features.shadows.contacts")
local depth = require("drp.features.shadows.depth")
local atlas = require("drp.features.shadows.atlas")
local config = require("drp.features.shadows.config")
local scheduler = require("drp.features.shadows.scheduler")
local metadata = require("drp.features.shadows.metadata")
local lights = require("drp.features.clustered.lights")
local engine_capacity = require("drp.features.clustered.config").shader_light_capacity
local native = require("drp.internal.native")

local M = {
	name = "shadows", label = "Shadows", get_properties = config.properties,
	requirements = { "compute_shaders", "storage_buffers", "clustered_resources", "float_render_targets" },
}
local state = {}

local function release()
	if state.sun then render.delete_render_target(state.sun) end
	if state.local_map then render.delete_render_target(state.local_map) end
	state.sun, state.local_map, state.scheduler, state.maps = nil, nil, nil, nil
end

function M.on_profile_changed(context)
	local settings = context.profile.settings
	local caps = context.capabilities or {}
	local cfg = config.resolve(settings.shadows, caps.limits)
	local old = state.cfg
	if not old or old.atlas_size ~= cfg.atlas_size or old.tile_size ~= cfg.tile_size
		or old.directional_atlas_size ~= cfg.directional_atlas_size
		or old.directional_tile_size ~= cfg.directional_tile_size then
		release()
	end
	state.cfg, state.stats, state.maps = cfg, {}, nil
	if state.scheduler then state.scheduler.config = cfg end
	state.reason = nil
	if not cfg.enabled then
		state.reason = "shadows disabled"
	elseif not settings.rendering or settings.rendering.path ~= "forward_plus" then
		state.reason = "shadows require Forward+"
	elseif not state.clear_predicate or not native.is_fullscreen_available() then
		state.reason = "shadow rendering unavailable"
	end
	for _, name in ipairs(M.requirements) do
		if not state.reason and (caps.features or {})[name] == false then state.reason = name .. " unavailable" end
	end
	for _, name in ipairs({ "max_samplers_per_stage", "max_textures_per_stage" }) do
		local count = (caps.limits or {})[name]
		if not state.reason and count and count > 0 and count < 8 then state.reason = "shadows need 8 fragment textures" end
	end
	state.unsupported = state.reason
	if state.reason then release() end
end

function M.initialize(context)
	state = {}
	if _G.render and _G.graphics and _G.vmath then
		state.contact_predicate = render.predicate({ "drp_shadow_contacts" })
		state.clear_predicate = render.predicate({ "drp_shadow_clear" })
		state.depth = depth.new("drp_shadow_")
	end
	M.on_profile_changed(context)
end

function M.finalize()
	release()
	state = {}
end

local function reserve(context, _, frame)
	state.contact_target, state.contact_result, state.contact_reason = nil, nil, nil
	state.maps, state.stats, state.reason = nil, {}, state.unsupported
	if state.reason then return end
	if not context.camera then
		state.reason = "waiting for a scene camera"
		return
	end
	local valid, snapshot, revision = pcall(native.get_shadow_lights)
	if not valid then
		state.reason = tostring(snapshot)
		return
	end
	local registered = {}
	for _, light in ipairs(snapshot) do
		-- An engine project can submit more lights than our shader capacity.
		-- The next index belongs to the first supplementary record.
		if light.index < engine_capacity then registered[#registered + 1] = light end
	end
	for _, light in ipairs(lights.shadows) do registered[#registered + 1] = light end
	state.stats.registered_lights = #registered
	if #registered == 0 then
		state.reason = "no shadow lights"
		release()
		return
	end

	-- Only a previously cached map can require a partial atlas clear.
	-- Reserve the triangle before the first geometry draw closes the list.
	if state.scheduler and next(state.scheduler.cache) then
		local ok, err = native.submit_fullscreen("/drp/features/shadows/clear.materialc")
		if not ok then
			state.reason = tostring(err or "shadow tile clear unavailable")
			return
		end
	end
	if state.cfg.contact_lights > 0 and state.cfg.contact_strength > 0 then
		state.contact_target, state.contact_reason = contacts.reserve(context)
	end
	frame["shadow.plan"] = { lights = registered, revision = revision + lights.revision }
end

local function draw(item, tile, sun, first, dirty_tiles)
	local cfg = state.cfg
	local key = sun and "sun" or "local_map"
	local size = sun and cfg.directional_atlas_size or cfg.atlas_size
	local tile_size = sun and cfg.directional_tile_size or cfg.tile_size
	local x, y = atlas.viewport(tile, size, tile_size)
	if first then
		state[key] = state[key] or depth.target("drp_shadow_" .. key, size)
		depth.begin(state.depth, state[key], dirty_tiles ~= nil)
	end
	if first and dirty_tiles then
		-- Clear every dirty viewport before any caster draws. Interleaving
		-- fullscreen clears and model draws left stale tiles on Metal.
		render.set_view(vmath.matrix4())
		render.set_projection(vmath.matrix4())
		render.set_depth_func(graphics.COMPARE_FUNC_ALWAYS)
		render.enable_material("drp_shadow_clear")
		for _, dirty in ipairs(dirty_tiles) do
			local left, bottom = atlas.viewport(dirty, size, tile_size)
			render.set_viewport(left, bottom, tile_size, tile_size)
			render.draw(state.clear_predicate)
		end
		render.disable_material()
	end

	-- One cleared border texel prevents neighbor leakage from clamped filter taps.
	render.set_viewport(x + 1, y + 1, tile_size - 2, tile_size - 2)
	render.set_view(item.view)
	render.set_projection(item.projection)
	render.set_depth_func(graphics.COMPARE_FUNC_LEQUAL)
	local constants = render.constant_buffer()
	constants.drp_shadow_clip = vmath.vector4(item.near, 1 / (item.far - item.near), 0, 0)
	local options = {
		constants = constants,
		frustum = item.matrix,
		frustum_planes = render.FRUSTUM_PLANES_ALL,
		sort_order = render.SORT_FRONT_TO_BACK,
	}
	depth.draw(state.depth, options)
end

local function produce(context, plan)
	state.scheduler = state.scheduler or scheduler.new(state.cfg)
	local jobs, stats = state.scheduler:plan(plan.lights, context.camera, plan.revision, draw)
	stats.registered_lights, stats.shadowed_lights = #plan.lights, #jobs
	state.stats = stats
	-- No retained tiles means no cache entries can reference this atlas.
	if state.sun and not next(state.scheduler.suns.allocations) then
		render.delete_render_target(state.sun)
		state.sun = nil
	end
	if state.local_map and not next(state.scheduler.locals.allocations) then
		render.delete_render_target(state.local_map)
		state.local_map = nil
	end
	if #jobs == 0 then
		state.reason = "no shadow views fit the current camera or budget"
		return
	end
	-- The point-light budget can demote every admitted light to PCF.
	-- Only request extra scene geometry when a soft filter will run.
	local prime_depth = false
	if state.cfg.depth_prepass then
		for _, job in ipairs(jobs) do
			local size = job.directional and job.light.angular_diameter or job.light.source_radius
			if job.level >= 3 and (size or 0) > 0 then
				prime_depth = true
				break
			end
		end
	end
	-- Bind both samplers even when only one type of light is present.
	local function binding(name, handle)
		return { sampler = name, target = handle, attachment = graphics.BUFFER_TYPE_COLOR0_BIT }
	end
	return {
		prime_depth = prime_depth,
		jobs = state.contact_target and jobs or nil,
		metadata = metadata.pack(jobs, state.cfg, lights.count, #lights.data / 4),
		textures = {
			binding("drp_shadow_local", state.local_map or state.sun),
			binding("drp_shadow_directional", state.sun or state.local_map),
		},
	}
end

local function render_maps(context, _, frame)
	local plan = frame["shadow.plan"]
	if not plan then return end
	local world = frame["shadow.world"]
	if world then
		local limits = (context.capabilities or {}).limits or {}
		local required = world.textures + 2
		for _, key in ipairs({ "max_samplers_per_stage", "max_textures_per_stage" }) do
			local n = limits[key]
			if n and n > 0 and n < required then
				state.reason = "shadows with GI need " .. required .. " fragment textures"
				release()
				return
			end
		end
	end
	local ok, maps = pcall(produce, context, plan)
	-- scene.begin restores the viewport, camera and draw state.
	if not ok or state.stats.updated_views > 0 then
		render.disable_material()
		render.set_render_target(render.RENDER_TARGET_DEFAULT)
	end
	if ok then
		frame["shadow.maps"], state.maps = maps, maps
	else
		state.scheduler, state.reason = nil, tostring(maps)
		if state.warning ~= state.reason then
			print("DRP shadows: " .. state.reason)
			state.warning = state.reason
		end
	end
end

local function draw_contacts(context, _, frame)
	state.contact_result, state.contact_reason = contacts.draw(context, frame, state.cfg,
		state.contact_predicate, state.contact_target)
	frame["shadow.contacts"] = state.contact_result
end

function M.build(graph)
	if not graph:setting("shadows", "enabled") or graph:setting("rendering", "path") ~= "forward_plus" then return end
	graph:pass({ name = "shadows.reserve", stage = "begin_frame", writes = { "shadow.plan" }, execute = reserve })
	graph:pass({ name = "shadows.render", stage = "render_before_scene", reads = { "shadow.plan" },
		optional = { "shadow.world" }, writes = { "shadow.maps" }, execute = render_maps })
	if graph:setting("shadows", "contact_lights", function(n) return (n or 0) > 0 end) then
		graph:pass({ name = "shadows.contacts", stage = "render_before_scene",
			reads = { "shadow.maps", "scene.linear_depth" }, optional = { "ao.filtered" },
			writes = { "shadow.contacts" }, ready = function() return state.contact_target ~= nil end,
			execute = draw_contacts })
	end
end

function M.get_debug_views()
	return {
		{ id = "shadows.directional", label = "Directional atlas", kind = "texture",
		  description = "Linear light-space depth for each directional cascade." },
		{ id = "shadows.local", label = "Local atlas", kind = "texture",
		  description = "Spot projections and the six faces of each point light." },
		{ id = "shadows.contacts", label = "Contact shadows", kind = "texture",
		  description = "Screen-space contact visibility for the highest-priority shadow lights." },
		{ id = "shadows.cascades", label = "Shadow cascades", kind = "scene",
		  description = "Directional cascade selection on scene geometry." },
	}
end

function M.get_debug_source(context, id)
	local maps = state.maps
	if not maps then return nil, state.reason or "no shadow maps this frame" end
	if id == "shadows.contacts" then
		local c = state.contact_result
		if not c then return nil, state.contact_reason or "contact shadows off" end
		return { target = c.target, width = c.width, height = c.height, mode = "contacts",
			attachment = graphics.BUFFER_TYPE_COLOR0_BIT }
	end
	if id == "shadows.cascades" then
		if not state.sun or not maps.pass or not maps.pass.rendered then return nil, "no directional shadows" end
		return { kind = "scene", width = context.viewport.width, height = context.viewport.height }
	end
	local sun = id == "shadows.directional"
	local handle = sun and state.sun or (id == "shadows.local" and state.local_map)
	if not handle then return nil, "atlas unused" end
	local size = sun and state.cfg.directional_atlas_size or state.cfg.atlas_size
	return { target = handle, width = size, height = size, mode = "shadow",
		tile_size = sun and state.cfg.directional_tile_size or state.cfg.tile_size,
		attachment = graphics.BUFFER_TYPE_COLOR0_BIT }
end

function M.get_diagnostics()
	local cfg, maps = state.cfg or {}, state.maps
	local result = {}
	for k, v in pairs(cfg) do result[k] = v end
	for k, v in pairs(state.stats or {}) do result[k] = v end
	result.available = maps ~= nil and maps.pass ~= nil and maps.pass.rendered == true
	result.depth_primed = result.available and maps.pass.depth_primed == true
	result.reason = state.reason or (maps and maps.reason)
	local active = result.available and state.contact_result
	result.contact_count = active and active.count or 0
	result.contact_bytes = active and active.width * active.height * 4 or 0
	result.contact_reason = state.contact_reason
	result.atlas_bytes = ((state.sun and cfg.directional_atlas_size^2 or 0)
		+ (state.local_map and cfg.atlas_size^2 or 0)) * (graphics and graphics.TEXTURE_FORMAT_R32F and 8 or 20)
	if result.available then
		result.debug_note = ("%s  |  %d lights  |  %d drawn, %d cached  |  %d PCSS points  |  %d contacts"):format(
			cfg.quality, result.shadowed_lights, result.updated_views, result.cached_views, result.pcss_points, result.contact_count)
	elseif maps and not result.reason then
		result.reason = "waiting for clustered shading"
	end
	return result
end

return M
