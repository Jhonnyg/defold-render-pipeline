local updates = require("drp.features.gi.transfer_updates")
local M = {}

local function vector(x, y, z, w)
	return { x = x, y = y or 0, z = z or 0, w = w or 0 }
end

function M.run()
	local old = _G.vmath
	_G.vmath = { vector4 = vector }
	local cache = updates.new()
	local state = {
		count = 0, data = { buffers = { [8] = 100 } }, gains = vector(1),
		poses = {}, support = {}, emission = {}, bounces = 4, atlas = true,
		temporal = true, multiscale = true, adaptive_filter = true, emission_bounce = true,
	}
	local eye, sky = vector(0, 0, 0, -1), vector(1)
	local filter, isolate = true, false
	local function frame(expected, local_change)
		local mode, reason, selective = updates.plan(cache, state, filter, isolate, eye, sky)
		assert(mode == expected, reason)
		assert(selective == (expected ~= 0 or local_change == true), reason)
	end
	local function refresh(local_change)
		frame(0, local_change)
		frame(1)
	end
	refresh()
	eye.x = 2
	frame(1)
	-- In-place changes must invalidate even if the caller reuses the same vectors.
	sky.y = 0.1
	refresh()
	state.gains.z = 0.2
	refresh()
	state.count = 1
	state.poses = {vector(1, 0, 0, 0.5), vector(1)}
	state.support[1], state.emission[1] = vector(1), vector(2)
	refresh(true)
	state.poses[1].y = 0.05
	refresh(true)
	state.poses[2].w = 2
	refresh(true)
	state.support[1].y = 0.25
	refresh(true)
	state.emission[1].x = 0
	refresh(true)
	-- A simultaneous change of a fixed term invalidates all cached rows.
	state.poses[1].z = 1
	state.gains.x = 2
	refresh()
	state.support[1].z = -1
	frame(0)
	frame(0)
	state.support[1].z = 0
	refresh()
	state.count = 0
	refresh(true)
	state.bounces = 2
	refresh()
	state.data.buffers[8] = 101
	refresh()
	state.adaptive_filter = false
	refresh()
	isolate = true
	refresh()
	state.emission_bounce = false
	refresh()
	-- Never read the temporally blended result as the single-scale input.
	state.multiscale = false
	frame(0)
	frame(2)
	frame(2)
	state.temporal = false
	refresh()
	filter = false
	refresh()
	for _, path in ipairs({1, 2}) do
		eye.w = path
		frame(0)
		frame(0)
		eye.w = -1
		refresh()
	end
	state.waiting = 1
	frame(0)
	state.waiting = 0
	refresh()
	state.data.sites = 2
	frame(0)
	state.data.sites = nil
	refresh()
	state.atlas = false
	refresh()
	eye.w, sky = 0, nil
	refresh()
	_G.vmath = old
	return true
end

return M
