local config = require("drp.internal.config")
local native = require("drp.internal.native")
local post = require("drp.internal.post")
local resources = require("drp.internal.resources")

local M = { name = "bloom", label = "Bloom", requirements = { "float_render_targets" } }
local state = { levels = 0, bytes = 0 }
local stages = { "down", "up", "composite" }
local sliders = {
	-- Key, label, default, upper limit, step.
	{ "intensity", "Intensity", 0.15, 2, 0.01 },
	{ "threshold", "Threshold", 1, 16, 0.05 },
	{ "soft_knee", "Soft knee", 0.5, 1, 0.01 },
	{ "radius", "Radius", 0.7, 1, 0.01 },
	{ "tint_r", "Tint red", 1, 2, 0.01 },
	{ "tint_g", "Tint green", 1, 2, 0.01 },
	{ "tint_b", "Tint blue", 1, 2, 0.01 },
}

local function number(value, entry)
	if type(value) ~= "number" or value ~= value or math.abs(value) == math.huge then return entry[3] end
	return math.max(0, math.min(entry[4], value))
end

function M.get_properties()
	local low = config.string("drp.bloom_quality", "high"):lower() == "low"
	local result = {
		{ id = "enabled", type = "boolean", path = "bloom.enabled", diagnostic_key = "enabled",
		  default = config.boolean("drp.bloom_enabled", false), ui = { label = "Enabled" } },
		{ id = "quality", type = "enum", path = "bloom.quality", diagnostic_key = "quality",
		  default = low and "low" or "high", options = { "low", "high" }, ui = { label = "Quality" } },
	}
	for _, entry in ipairs(sliders) do
		local key, label, _, limit, step = unpack(entry)
		result[#result + 1] = {
			id = key, type = "number", path = "bloom." .. key, diagnostic_key = key,
			default = number(tonumber(config.string("drp.bloom_" .. key, "")), entry),
			limits = { min = 0, max = limit }, ui = { label = label, min = 0, max = limit, step = step },
		}
	end
	return result
end

function M.initialize()
	assert(resources.declare("bloom.pyramid", { type = "render_target", owner = "bloom", color = "rgba16f" }))
	state = { down = {}, up = {}, constants = {}, levels = 0, bytes = 0 }
	if _G.render and _G.graphics and _G.vmath then
		for _, stage in ipairs(stages) do
			state[stage .. "_predicate"] = render.predicate({ "drp_bloom_" .. stage })
		end
	end
end

local function unavailable_reason(context, outputs)
	if not state.enabled then return "disabled by profile" end
	if state.intensity == 0 then return "zero intensity" end
	if not context.camera then return "no active scene camera" end
	if not outputs or not outputs.linear_target then return "requires active HDR" end
	local caps = context.capabilities or {}
	local limits = caps.limits or {}
	if (limits.max_textures_per_stage or 2) < 2 or (limits.max_samplers_per_stage or 2) < 2 then
		return "bloom requires two samplers"
	end
	local viewport = context.viewport
	local last = state.failure
	if last and last.width == viewport.width and last.height == viewport.height
		and last.quality == state.quality then
		return last.reason
	end
	state.failure = nil
	for _, stage in ipairs(stages) do
		local ok, err = native.submit_fullscreen("/drp/features/bloom/" .. stage .. ".materialc")
		if not ok then return "bloom submission failed: " .. tostring(err) end
	end
end

local function reserve(width, height)
	local low = state.quality == "low"
	local count = low and 4 or 6
	local w, h = width, height
	for i = 1, count do
		local divisor = i == 1 and low and 4 or 2
		w, h = math.ceil(w / divisor), math.ceil(h / divisor)
		local down, err = post.acquire(w, h, graphics.TEXTURE_FORMAT_RGBA16F)
		if not down then return err end
		state.down[i] = down
		local last_level = i == count or (w == 1 and h == 1)
		if not last_level then
			local up, up_err = post.acquire(w, h, graphics.TEXTURE_FORMAT_RGBA16F)
			if not up then return up_err end
			state.up[i] = up
		end
		state.bytes = state.bytes + w * h * (last_level and 8 or 16)
		state.levels = i
		if last_level then break end
	end
end

function M.begin_frame(context, outputs)
	local settings = context.profile.settings.bloom
	if type(settings) ~= "table" then settings = {} end
	state.enabled = settings.enabled == true
	state.quality = settings.quality == "low" and "low" or "high"
	for _, entry in ipairs(sliders) do state[entry[1]] = number(settings[entry[1]], entry) end
	state.source, state.produced = nil, nil
	state.levels, state.bytes = 0, 0
	for i = #state.down, 1, -1 do state.down[i], state.up[i] = nil, nil end
	if context.transition or not state.enabled then state.failure = nil end
	state.reason = unavailable_reason(context, outputs)
	if state.reason then return end

	-- Reserve every level before drawing. If even one fails, return all
	-- leases to the pool and let the existing HDR presentation run alone.
	local width, height = context.viewport.width, context.viewport.height
	state.reason = reserve(width, height)
	if state.reason then
		for _, target in ipairs(state.down) do post.cancel(target) end
		for _, target in ipairs(state.up) do post.cancel(target) end
		state.failure = { width = width, height = height, quality = state.quality, reason = state.reason }
		state.levels, state.bytes = 0, 0
		return
	end
	state.source = outputs.linear_target
end

local function draw(index, stage, target, source, settings, detail)
	local constants = state.constants[index] or render.constant_buffer()
	state.constants[index] = constants
	constants.bloom_filter = settings
	render.set_render_target(target.target)
	render.set_viewport(0, 0, target.width, target.height)
	render.enable_texture("bloom_source", source, graphics.BUFFER_TYPE_COLOR0_BIT)
	if detail then render.enable_texture("bloom_detail", detail.target, graphics.BUFFER_TYPE_COLOR0_BIT) end
	render.enable_material("drp_bloom_" .. stage)
	render.draw(state[stage .. "_predicate"], { constants = constants })
	render.disable_material()
	if detail then render.disable_texture("bloom_detail") end
	render.disable_texture("bloom_source")
end

function M.resolve_scene(context, pass)
	if not state.source or not pass.rendered or pass.target ~= state.source or state.produced then return end
	post.fullscreen()
	local source = pass.resolved_color or pass.target
	local width, height = context.viewport.width, context.viewport.height
	for i, target in ipairs(state.down) do
		local step = i == 1 and state.quality == "low" and 2 or 1
		local settings = vmath.vector4(step / width, step / height, i == 1 and state.threshold or -1, state.soft_knee)
		draw(i, "down", target, source, settings)
		source, width, height = target.target, target.width, target.height
	end
	for i = state.levels - 1, 1, -1 do
		local target = state.up[i]
		local settings = vmath.vector4(1 / width, 1 / height, state.radius, 0)
		draw(state.levels + i, "up", target, source, settings, state.down[i])
		source, width, height = target.target, target.width, target.height
	end
	-- Let presentation combine the glow and scene in linear space.
	pass.bloom = { target = source, predicate = state.composite_predicate, intensity = state.intensity,
		tint_r = state.tint_r, tint_g = state.tint_g, tint_b = state.tint_b }
	state.produced = context.frame
end

function M.get_debug_views()
	return {
		{ id = "bloom.prefilter", label = "Bloom highlights", kind = "texture",
		  description = "HDR highlights after the soft threshold." },
		{ id = "bloom.result", label = "Bloom glow", kind = "texture",
		  description = "Reconstructed bloom before tint and intensity." },
	}
end

function M.get_debug_source(context, id)
	if not state.produced or state.produced ~= context.frame then return nil, state.reason or "bloom did not run" end
	if id ~= "bloom.prefilter" and id ~= "bloom.result" then return nil, "unknown bloom view" end
	local entry = id == "bloom.result" and state.up[1] or state.down[1]
	return { target = entry.target, width = entry.width, height = entry.height,
		attachment = graphics.BUFFER_TYPE_COLOR0_BIT, mode = "hdr" }
end

function M.get_diagnostics()
	local first = state.levels > 0 and state.down[1]
	local info = {
		enabled = state.enabled, quality = state.quality, available = state.produced ~= nil, reason = state.reason,
		width = first and first.width or 0, height = first and first.height or 0,
		levels = state.levels, target_bytes = state.bytes, passes = math.max(0, 2 * state.levels - 1),
	}
	if first then
		info.debug_note = ("%dx%d  |  %d levels  |  %.1f MiB"):format(first.width, first.height, state.levels, state.bytes / 1048576)
	end
	for _, entry in ipairs(sliders) do info[entry[1]] = state[entry[1]] end
	return info
end

function M.finalize()
	state = { levels = 0, bytes = 0 }
end

function M.build(graph)
	graph:hook("begin_frame", { optional = { "hdr.target" } })
	if graph:setting("bloom", "enabled") then
		graph:hook("resolve_scene", {
			reads = { "scene.color" }, optional = { "scene.resolved", "scene.blurred", "scene.lens" }, writes = { "post.bloom" },
		})
	end
end

return M
