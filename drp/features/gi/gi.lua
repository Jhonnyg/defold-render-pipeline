-- One static collection. The engine LightBuffer drives both the surface
-- transfer solve and the direct lighting of the visible scene.
local config = require("drp.internal.config")
local native = require("drp.internal.native")
local reader = require("drp.features.gi.package")

local M = {
	name = "gi",
	label = "Surface GI",
	requirements = { "compute_shaders", "storage_buffers", "clustered_resources", "float_render_targets" },
}
local SUN_SIZE, SPOT_SIZE = 2048, 1024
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

local function load(context, path)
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
	state.sun = shadow_target("drp_gi_sun", SUN_SIZE)
	state.spot = shadow_target("drp_gi_spot", SPOT_SIZE)
	state.opaque = render.predicate({ "drp_cluster_opaque" })
	state.mask = render.predicate({ "drp_cluster_mask" })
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

-- Each message replaces the override. An empty table restores profile gains.
function M.on_message(_, id, message)
	if id == hash("gi_lighting") then
		state.override = message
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
	state.filter = state.surface and settings.gi_filter == true
	state.strength = gain(settings.gi_strength)
	state.gains = vmath.vector4(gain(override.base or settings.gi_base),
		gain(override.a or settings.gi_a), gain(override.b or settings.gi_b), 0)
	state.pass = nil
	state.ready = state.data and context.camera and profile.rendering and profile.rendering.path == "forward_plus"
end

local function draw_shadow(target, size, prefix)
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
	render.enable_material(prefix .. "_opaque")
	render.draw(state.opaque)
	render.draw(state.model)
	render.enable_material(prefix .. "_mask")
	render.draw(state.mask)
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
	draw_shadow(state.sun, SUN_SIZE, "drp_gi_depth")
	draw_shadow(state.spot, SPOT_SIZE, "drp_gi_spot")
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

local function solve(data, filter)
	state.compute.gi_gains = state.gains
	render.enable_texture("gi_shadow", state.sun, graphics.BUFFER_TYPE_COLOR0_BIT)
	render.enable_texture("gi_spot_shadow", state.spot, graphics.BUFFER_TYPE_COLOR0_BIT)
	dispatch("sources", math.ceil(data.n / 128))
	render.disable_texture("gi_spot_shadow")
	render.disable_texture("gi_shadow")
	dispatch("groups", math.ceil(data.groups / 64))
	-- One workgroup per patch, split large graphs across two dimensions.
	dispatch("gather", math.min(32768, data.n), math.ceil(data.n / 32768))
	if filter then dispatch("filter", math.ceil(data.n / 64)) end
	render.set_compute()
end

function M.prepare_scene(context, pass)
	if not state.ready or pass.lighting_path ~= "clustered" then return end
	local data = state.data
	local view = context.debug and context.debug.view
	local mode = view == "gi.indirect" and 1 or view == "gi.coverage" and 2 or 0
	local strength = state.enabled and view ~= "gi.direct" and state.strength or 0
	local filter = state.filter and strength > 0 and mode ~= 2

	-- The generated collection omits fixed lights. Keep their direct term
	-- and both shadow maps even when the diffuse bounce is disabled.
	solve(data, filter)
	pass.constants.gi_lookup = vmath.vector4(data.binding_tag, data.rows, 0, 0)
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
		{ id = "filter", type = "boolean", path = "lighting.gi_filter", diagnostic_key = "filter",
			default = config.boolean("drp.gi_filter", false), ui = { label = "Smooth patches" } },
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
	return {
		available = state.pass ~= nil, reason = state.reason,
		enabled = state.enabled, surface = state.surface, filter = state.filter, strength = state.strength,
		base = state.gains and state.gains.x, a = state.gains and state.gains.y, b = state.gains and state.gains.z,
		patches = data.n, groups = data.groups, buffer_bytes = data.bytes, prebound = (data.binding_tag or 0) > 0,
	}
end

return M
