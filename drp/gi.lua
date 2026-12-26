-- Dynamic receivers for one active Surface GI collection.
-- Register from game scripts. Call update once per frame from the camera.
local character = require("drp.features.gi.character")
local M = {}
local LIMIT = require("drp.features.gi.config").max_proxies
local entries, candidates = {}, {}
local next_owner, submitted = 0, false

local function find(url)
	for i, entry in ipairs(entries) do
		if entry.url == url then return i end
	end
end

local function finite(n)
	return type(n) == "number" and math.abs(n) < math.huge
end

--- Register or replace a model. Bounds and overrides are local to the game object.
-- albedo is linear RGB reflectance. Optional emission is the emitted radiance
-- in linear RGB, independent of the model's material and incident lighting.
-- Other options are priority, center, radius, or rig with near/far distances.
function M.register(component, options)
	local url = msg.url(component)
	local o = options or {}
	local index = find(url)
	local owner = index and entries[index].owner or next_owner + 1
	assert(owner <= 16777216, "GI owner id exhausted")
	local color = o.albedo or vmath.vector3(0.72)
	assert(finite(color.x) and finite(color.y) and finite(color.z)
		and color.x >= 0 and color.y >= 0 and color.z >= 0, "invalid GI albedo")
	local emission = o.emission
	if emission then
		assert(finite(emission.x) and finite(emission.y) and finite(emission.z)
			and emission.x >= 0 and emission.y >= 0 and emission.z >= 0, "invalid GI emission")
		emission = vmath.vector4(emission.x, emission.y, emission.z, 0)
	end
	local entry = {
		emission = emission,
		url = url, root = msg.url(url.socket, url.path, nil),
		owner = owner,
		albedo = vmath.vector4(color.x, color.y, color.z, 1),
		priority = o.priority or 0
	}
	assert(finite(entry.priority), "invalid GI priority")
	if o.rig then
		entry.skin = character.bind(url, o.rig, entry.owner, entry.albedo, o.near, o.far)
		entry.skin.emission = emission
		entry.radius = o.rig.extent * 0.5
		entry.cost = o.rig.far
	else
		entry.cost = 1
		if o.radius ~= nil then
			entry.radius = o.radius
			entry.center = o.center or vmath.vector3()
		else
			local bounds = model.get_aabb(url)
			local half = (bounds.max - bounds.min) * 0.5
			entry.radius = math.max(half.x, half.y, half.z)
			entry.center = o.center or (bounds.max + bounds.min) * 0.5
		end
	end
	assert(finite(entry.radius) and entry.radius > 0, "empty GI bounds, supply a positive local radius")
	if entry.center then
		assert(finite(entry.center.x) and finite(entry.center.y) and finite(entry.center.z), "invalid GI center")
	end
	if not index then next_owner = owner end
	entries[index or #entries + 1] = entry
	return url
end

--- Safe to call from final even if the actor has already been removed.
function M.unregister(component)
	local index = find(msg.url(component))
	if index then table.remove(entries, index) end
end

local function preferred(a, b)
	if a.priority ~= b.priority then return a.priority > b.priority end
	if a.score ~= b.score then return a.score > b.score end
	return a.owner < b.owner
end

-- A small preference for residents prevents similarly sized actors
-- swapping every frame at the budget cut.
local function consider(entry, eye)
	local scale = go.get_world_scale(entry.root)
	local radius = entry.radius * math.max(math.abs(scale.x), math.abs(scale.y), math.abs(scale.z))
	if radius <= 0 then return end
	local p = go.get_world_position(entry.root)
	if entry.center then
		p = p + vmath.rotate(go.get_world_rotation(entry.root), vmath.mul_per_elem(scale, entry.center))
	end
	entry.position, entry.size = p, radius
	entry.score = radius * radius / math.max(1e-6, vmath.length_sqr(p - eye))
	if entry.active then entry.score = entry.score * 1.15 end
	candidates[#candidates + 1] = entry
end

--- Submit one coherent set after movement. Returns slots used and actors waiting.
function M.update(eye)
	if #entries == 0 and not submitted then return 0, 0 end
	for i = #entries, 1, -1 do
		local entry = entries[i]
		if go.exists(entry.root) then
			consider(entry, eye)
			entry.active = false
		else
			table.remove(entries, i)
		end
	end

	-- A cheaper actor can still fit after larger rigs have been skipped.
	table.sort(candidates, preferred)
	-- Reserve each selected actor's cheapest representation before spending
	-- spare slots on close-up limbs. Never send half a character.
	local spare = LIMIT
	for _, entry in ipairs(candidates) do
		if entry.cost <= spare then
			entry.active = true
			spare = spare - entry.cost
		end
	end
	local actors, selected = {}, 0
	for i = 1, #candidates do
		local entry = candidates[i]
		candidates[i] = nil
		if entry.active then
			if entry.skin then
				local detail = 0
				if #entry.skin.rig.bones <= spare + entry.cost then
					detail = character.detail(entry.skin, eye)
				end
				local count = character.append(entry.skin, actors, eye, detail)
				spare = spare + entry.cost - count
				entry.active = count > 0
			else
				local p = entry.position
				actors[#actors + 1] = { sphere = vmath.vector4(p.x, p.y, p.z, entry.size),
					owner = entry.owner, albedo = entry.albedo, emission = entry.emission }
			end
			if entry.active then selected = selected + 1 end
		end
	end
	local waiting = #entries - selected
	if #entries > 0 or submitted then
		msg.post("@render:", "gi_proxies", { actors = actors, waiting = waiting })
	end
	submitted = #entries > 0
	return #actors, waiting
end

--- Release the collection's actors and clear any residual lighting.
function M.clear()
	entries, candidates = {}, {}
	if submitted then msg.post("@render:", "gi_proxies", { actors = {} }) end
	next_owner, submitted = 0, false
end

return M
