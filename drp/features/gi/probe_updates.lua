-- CPU scheduler for the probe atlas alone. Automatic transfer reuse
-- schedules the full range here and makes the reuse decision on the GPU.
local M = {}

function M.new(mode)
	if mode ~= "dirty" and mode ~= "staggered" then mode = "always" end
	return { mode = mode, poses = {}, emission = {}, first = 0, count = 0 }
end

function M.invalidate(cache, continuous)
	if continuous then
		cache.moving = true
	else
		cache.valid = false
	end
end

local function changed(a, b)
	return not a or a.x ~= b.x or a.y ~= b.y or a.z ~= b.z or a.w ~= b.w
end

-- Proxy messages replace their vectors, so retaining the last pose does
-- not require copying all the components each frame. Any moving proxy
-- can change a shadow, even when it has no emission.
local function inputs(cache, state, sky)
	local reset = cache.actors ~= state.count or changed(cache.gains, state.gains)
		or changed(cache.sky, sky) or cache.bounce ~= state.emission_bounce or cache.bounces ~= state.bounces
	for i = 1, state.count do
		local pose = state.poses[2*i-1]
		if changed(cache.poses[i], pose) then cache.moving = true end
		if changed(cache.emission[i], state.emission[i]) then reset = true end
		cache.poses[i], cache.emission[i] = pose, state.emission[i]
	end
	cache.actors, cache.gains, cache.sky = state.count, state.gains, sky
	cache.bounce = state.emission_bounce
	cache.bounces = state.bounces
	return reset
end

-- Return a contiguous range in probe units. Always populate the entire
-- atlas before the first sample. Never reuse data across a fallback or
-- another mode that may have overwritten the shared scratch buffer.
function M.plan(cache, state, sky)
	local total = state.data.probes
	cache.first, cache.count = 0, total
	if not state.atlas or not sky then
		cache.valid = false
		if not sky then cache.count = 0 end
		return
	end
	if cache.mode ~= "always" and not state.data.sites then
		local reset = inputs(cache, state, sky)
		-- An untracked caster can disappear without changing a tracked pose.
		local overflow = (state.waiting or 0) > 0
		reset = reset or overflow or cache.overflow
		cache.overflow = overflow
		if reset or not cache.valid then
			cache.pending = nil
		elseif cache.mode == "staggered" and total > 1 and (cache.moving or cache.pending) then
			-- A moving frame dirties both halves. Finish the other half
			-- after motion stops so the last pose cannot stay half lit.
			local split = math.ceil(total/2)
			local second = cache.pending == 2
			cache.first = second and split or 0
			cache.count = second and total-split or split
			cache.pending = cache.moving and (second and 1 or 2) or nil
		elseif not cache.moving then
			cache.count = 0
		end
	end
	cache.moving = false
	cache.valid = true
end

return M
