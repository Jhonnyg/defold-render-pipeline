-- Camera-independent inputs to the surface solve. The GPU compares native
-- lights separately, so a light change takes effect in the same frame.
local M = {}

function M.new()
	return { actors = {} }
end

local function changed(a, b)
	return not a or a.x ~= b.x or a.y ~= b.y or a.z ~= b.z or a.w ~= b.w
end

-- Keep scalar copies. A caller can reuse and mutate its vectors between frames.
local function vector(cache, key, value)
	if not changed(cache[key], value) then return false end
	cache[key] = vmath.vector4(value.x, value.y, value.z, value.w)
	return true
end

local function actors(cache, state)
	local dirty = cache.count ~= state.count
	cache.count = state.count
	for i = 1, state.count do
		local item = cache.actors[i] or {}
		cache.actors[i] = item
		if vector(item, "pose", state.poses[2*i-1]) then dirty = true end
		if vector(item, "color", state.poses[2*i]) then dirty = true end
		if vector(item, "support", state.support[i]) then dirty = true end
		if vector(item, "emission", state.emission[i]) then dirty = true end
	end
	return dirty
end

-- Return zero to force all passes, or a candidate mode for update.cp.
-- The flag is reset on every unsupported frame, including the first frame
-- after returning to a cacheable path. Never expose overwritten scratch.
function M.plan(cache, state, filter, isolate, eye, sky)
	local reason
	if eye.w > 0 then reason = "view-dependent links"
	elseif state.data.sites then reason = "volume"
	elseif (state.waiting or 0) > 0 then reason = "untracked actors"
	else
		for i = 1, state.count do
			if state.support[i].z < 0 then reason = "skinned caster" break end
		end
	end
	if reason then
		cache.valid = false
		return 0, reason, false
	end

	local moved = actors(cache, state)
	local gains = vector(cache, "gains", state.gains)
	local reflected = sky and vector(cache, "sky", sky)
	local dirty = not cache.valid or gains or reflected or cache.storage ~= state.data.buffers[8]
		or cache.filter ~= filter or cache.adaptive ~= state.adaptive_filter
		or cache.multiscale ~= state.multiscale or cache.temporal ~= state.temporal
		or cache.bounces ~= state.bounces or cache.inject ~= state.emission_bounce
		or cache.isolate ~= isolate or cache.relight ~= eye.w or cache.atlas ~= state.atlas
	cache.valid, cache.storage = true, state.data.buffers[8]
	cache.filter, cache.adaptive = filter, state.adaptive_filter
	cache.multiscale, cache.temporal = state.multiscale, state.temporal
	cache.bounces, cache.inject = state.bounces, state.emission_bounce
	cache.isolate, cache.relight, cache.atlas = isolate, eye.w, state.atlas
	if dirty then return 0, "inputs", false end
	if moved then return 0, "actors", true end
	-- With multiscale filtering the intermediate spatial result remains
	-- available in memory_data. Otherwise replay the first filter so history
	-- never feeds its blended output back as a new spatial input.
	if filter and state.temporal and not state.multiscale then return 2, "check lights", true end
	return 1, "check lights", true
end

return M
