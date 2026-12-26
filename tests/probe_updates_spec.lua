local updates = require("drp.features.gi.probe_updates")
local M = {}

local function vector(x)
	return { x = x, y = 0, z = 0, w = 1 }
end

function M.run()
	local state = {
		atlas = true, data = { probes = 3 }, gains = vector(1), emission_bounce = true,
		count = 0, poses = {}, emission = {},
	}
	local cache, sky = updates.new("invalid"), vector(1)
	local function frame(count, first)
		updates.plan(cache, state, sky)
		assert(cache.first == (first or 0) and cache.count == count)
	end
	assert(cache.mode == "always")
	frame(3)
	frame(3)
	cache = updates.new("dirty")
	frame(3)
	state.gains, sky = vector(1), vector(1)
	frame(0)
	state.gains = vector(0)
	frame(3)
	sky = vector(2)
	frame(3)
	state.emission_bounce = false
	frame(3)
	state.count, state.poses[1], state.emission[1] = 1, vector(1), vector(0)
	frame(3)
	state.poses[1] = vector(1)
	frame(0)
	state.poses[1] = vector(2)
	frame(3)
	updates.invalidate(cache, true)
	frame(3)
	frame(0)
	state.atlas = false
	frame(3)
	state.atlas = true
	frame(3)
	sky = nil
	frame(0)
	sky = vector(2)
	frame(3)
	state.waiting = 1
	frame(3)
	state.waiting = 0
	frame(3)
	frame(0)
	state.data.sites = 3
	frame(3)
	state.data.sites = nil

	cache = updates.new("staggered")
	frame(3)
	for i = 1, 3 do
		state.poses[1] = vector(i)
		if i == 2 then frame(1, 2) else frame(2) end
	end
	frame(1, 2)
	frame(0)
	updates.invalidate(cache, true)
	frame(2)
	updates.invalidate(cache)
	frame(3)
	frame(0)
	state.poses[1], state.emission[1] = vector(4), vector(1)
	frame(3)
	state.count = 0
	frame(3)
	state.data.probes = 1
	updates.invalidate(cache, true)
	frame(1)
	frame(0)
	state.gains = vector(3)
	frame(1)
	return true
end

return M
