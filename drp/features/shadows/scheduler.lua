local atlas = require("drp.features.shadows.atlas")
local views = require("drp.features.shadows.views")

local M = {}
M.__index = M

function M.new(config)
	return setmetatable({
		config = config,
		locals = atlas.new(config.local_capacity),
		suns = atlas.new(config.directional_capacity),
		cache = {},
	}, M)
end

-- A light is admitted atomically, but unchanged views cost no draw budget.
-- Light indices may be reassigned without invalidating the stored projections.
local function reuse(entry, items)
	if not entry or not items then return nil, 0 end
	local keep, count = {}, 0
	for i, item in ipairs(items) do
		local old = entry.items[i]
		if old.view == item.view and old.projection == item.projection then
			keep[i], count = true, count + 1
		end
	end
	return keep, count
end

local function higher_priority(a, b)
	if a.priority ~= b.priority then return a.priority > b.priority end
	return a.id < b.id
end

-- Reserve both storage and update work before admitting a light. Rotating
-- dirty maps between frames would make shadowed lights alternate on and off.
function M:plan(lights, camera, revision, draw)
	local cfg = self.config
	local stats = { updated_views = 0, cached_views = 0, deferred_views = 0, dropped_lights = 0, pcss_points = 0 }
	local jobs, ranked = {}, {}
	for i, light in ipairs(lights) do ranked[i] = light end
	table.sort(ranked, higher_priority)

	local function pool(tiles, limit)
		return { atlas = tiles, selected = {}, space = tiles.capacity, remaining = limit }
	end
	local suns = pool(self.suns, cfg.max_shadowed_directional_lights)
	local locals = pool(self.locals, cfg.max_shadowed_local_lights)

	for _, light in ipairs(ranked) do
		local sun = light.type == 0
		local group = sun and suns or locals
		local count = sun and cfg.directional_cascades or (light.type == 1 and 6 or 1)
		local id = light.id
		local entry = light.cache and self.cache[id]
		if entry and (entry.revision ~= revision or entry.tiles ~= group.atlas.allocations[id]
			or #entry.items ~= count) then entry = nil end
		local budget = cfg.max_updates_per_frame - stats.updated_views
		if group.remaining == 0 or group.space < count then
			stats.dropped_lights = stats.dropped_lights + 1
		elseif count > budget and not entry then
			-- No reason to construct six cube views when only a spot fits.
			stats.deferred_views = stats.deferred_views + count
		else
			-- Bound per-fragment work independently of atlas space and redraws.
			-- Only admitted lights consume a PCSS slot, including cached ones.
			local level = cfg.level or 2
			local point = light.type == 1 and level >= 3
			if point and stats.pcss_points >= cfg.max_pcss_point_lights then level = 2 end
			local items, splits
			if sun then
				items, splits = views.directional(light, camera, cfg, entry and entry.items)
			else
				items = views.local_light(light, cfg, level)
			end
			local keep, reused = reuse(entry, items)
			local cost = count - reused
			if not items then
				stats.dropped_lights = stats.dropped_lights + 1
			elseif cost > budget then
				stats.deferred_views = stats.deferred_views + count
			else
				if point and level >= 3 then stats.pcss_points = stats.pcss_points + 1 end
				group.selected[id] = count
				group.remaining, group.space = group.remaining - 1, group.space - count
				jobs[#jobs + 1] = {
					light = light, items = items, splits = splits, directional = sun, keep = keep, level = level,
				}
				if reused > 0 and not group.dirty then group.dirty = {} end
				stats.cached_views = stats.cached_views + reused
				stats.updated_views = stats.updated_views + cost
			end
		end
	end

	-- Free evicted lights before assigning new tiles. Retain all compatible
	-- allocations even when submission order or light indices have changed.
	atlas.retain(self.suns, suns.selected)
	atlas.retain(self.locals, locals.selected)
	self.cache = {}
	-- Resolve all allocations up front so partial atlas updates can clear
	-- their dirty tiles together, leaving cached views untouched.
	for _, job in ipairs(jobs) do
		local id = job.light.id
		local group = job.directional and suns or locals
		local tiles = assert(atlas.allocate(group.atlas, id, #job.items))
		job.tiles = tiles
		if group.dirty then
			for i, tile in ipairs(tiles) do
				if not job.keep or not job.keep[i] then
					group.dirty[#group.dirty + 1] = tile
				end
			end
		end
	end

	-- Draw in atlas order to keep one render pass per target, even when
	-- local and directional lights interleave in the priority ranking.
	for _, sun in ipairs({ true, false }) do
		local first = true
		local group = sun and suns or locals
		for _, job in ipairs(jobs) do
			if job.directional == sun then
				for i, item in ipairs(job.items) do
					if not job.keep or not job.keep[i] then
						draw(item, job.tiles[i], sun, first, group.dirty)
						first = false
					end
				end
				if job.light.cache then
					self.cache[job.light.id] = { revision = revision, tiles = job.tiles, items = job.items }
				end
			end
		end
	end
	return jobs, stats
end

return M
