-- Graph declarations carry logical resources. GPU handles live in the frame,
-- never in a cached plan. Each new version of a color has a distinct name.
local utils = require("drp.internal.utils")
local M = {}
local Builder, Plan = {}, {}
Builder.__index, Plan.__index = Builder, Plan

-- Defold closes the render list on the first draw. All submission and
-- reservation callbacks must run before any geometry or fullscreen work.
local stages = { "begin_frame", "render_before_scene", "configure_scene",
	"prepare_scene", "scene", "resolve_scene", "render_after_scene" }
local rank = {}
for i, stage in ipairs(stages) do rank[stage] = i end

function M.new(settings)
	return setmetatable({ settings = settings or {}, keys = {}, nodes = {}, names = {}, writers = {} }, Builder)
end

local function setting(settings, group, name)
	local values = settings[group]
	if type(values) == "table" then return values[name] end
end

-- Only settings consulted while declaring passes affect the plan cache.
local function plan_key(settings, group, name, select_key)
	local value = setting(settings, group, name)
	if select_key then return select_key(value) end
	return value
end

function Builder:setting(group, name, select_key)
	local value = plan_key(self.settings, group, name, select_key)
	assert(type(value) ~= "table", "graph settings must be scalar")
	self.keys[#self.keys + 1] = { group, name, value, select_key }
	return value
end

function Builder:pass(node)
	assert(type(node.name) == "string" and node.name ~= "", "pass needs a name")
	assert(not self.names[node.name], "duplicate pass " .. node.name)
	assert(rank[node.stage], node.name .. " has an invalid stage")
	assert(type(node.execute) == "function", node.name .. " needs an execute callback")
	for _, key in ipairs({ "ready", "accepts" }) do
		assert(node[key] == nil or type(node[key]) == "function", node.name .. "." .. key .. " must be callable")
	end
	self.names[node.name] = true
	self.nodes[#self.nodes + 1] = node
	for _, field in ipairs({ "reads", "optional", "observes", "writes" }) do
		local list = node[field] or {}
		assert(type(list) == "table" and (next(list) == nil or utils.is_array(list)), "expected an array for " .. field)
		for _, name in ipairs(list) do
			assert(type(name) == "string" and name ~= "", "invalid resource in " .. node.name)
			if field == "writes" then
				assert(not self.writers[name], "multiple writers for " .. name)
				self.writers[name] = node
			end
		end
	end
end

-- A hook is just a pass with an existing feature callback and side effects.
function Builder:hook(stage, spec)
	local feature = assert(self.feature)
	local node = utils.copy(spec or {})
	node.stage, node.name = stage, feature.name .. "." .. stage
	node.execute, node.keep = feature[stage], true
	self:pass(node)
end

function Builder:feature_passes(feature)
	self.feature = feature
	if feature.build then
		feature.build(self)
	else
		for _, stage in ipairs(stages) do
			if stage ~= "scene" and feature[stage] then self:hook(stage) end
		end
	end
	self.feature = nil
end

function Builder:compile()
	local live, edges, order = {}, {}, {}
	local function retain(node)
		if live[node] then return end
		live[node] = true
		for _, field in ipairs({ "reads", "optional" }) do
			for _, name in ipairs(node[field] or {}) do
				local producer = self.writers[name]
				if producer then retain(producer) end
			end
		end
	end
	for _, node in ipairs(self.nodes) do
		if node.keep or not node.writes or #node.writes == 0 then retain(node) end
	end
	-- An observer can borrow existing work without making it necessary.
	for _, node in ipairs(self.nodes) do
		local deps = {}
		edges[node] = deps
		for _, field in ipairs({ "reads", "optional", "observes" }) do
			for _, name in ipairs(node[field] or {}) do
				local producer = self.writers[name]
				assert(producer or field ~= "reads", node.name .. " needs missing resource " .. name)
				if producer and (field ~= "observes" or live[producer]) then
					assert(rank[producer.stage] <= rank[node.stage], node.name .. " reads " .. name .. " before its stage")
					deps[producer] = true
				end
			end
		end
	end
	-- Stable topological sort. Validate even culled subgraphs so an invalid
	-- declaration cannot hide until a debug view or an extra consumer appears.
	local done = {}
	for _, stage in ipairs(stages) do
		while true do
			local next_node, blocked
			for _, node in ipairs(self.nodes) do
				if node.stage == stage and not done[node] then
					local ready = true
					for producer in pairs(edges[node]) do
						if not done[producer] then ready = false break end
					end
					if ready then next_node = node break end
					blocked = node.name
				end
			end
			if not next_node then
				assert(not blocked, "render graph cycle at " .. tostring(blocked))
				break
			end
			done[next_node] = true
			order[#order + 1] = next_node
		end
	end

	local info = { passes = {}, resources = {}, culled = {} }
	local plan = setmetatable({ keys = self.keys, stages = {}, required = {}, readers = {}, info = info }, Plan)
	for _, node in ipairs(order) do
		if live[node] then
			local list = plan.stages[node.stage] or {}
			list[#list + 1] = node
			plan.stages[node.stage] = list
			local index = #info.passes + 1
			info.passes[index] = { name = node.name, stage = node.stage }
			for _, field in ipairs({ "reads", "optional", "observes" }) do
				for _, name in ipairs(node[field] or {}) do
					local resource = info.resources[name]
					if resource then
						resource.last = index
						resource.readers[#resource.readers + 1] = node.name
						if field ~= "observes" then
							plan.required[name] = true
							local readers = plan.readers[name] or {}
							readers[#readers + 1] = node
							plan.readers[name] = readers
						end
					end
				end
			end
			for _, name in ipairs(node.writes or {}) do
				info.resources[name] = { writer = node.name, readers = {}, first = index, last = index }
			end
		else
			info.culled[#info.culled + 1] = node.name
		end
	end
	return plan
end

function Plan:matches(settings)
	for _, key in ipairs(self.keys) do
		if plan_key(settings, key[1], key[2], key[4]) ~= key[3] then return false end
	end
	return true
end

function Plan:describe()
	return utils.copy(self.info)
end

function Plan:needed(name, context, preparing)
	local readers = self.readers[name]
	if readers then
		for _, reader in ipairs(readers) do
			if (preparing or not reader.ready or reader.ready(context)) and
				(not reader.accepts or reader.accepts(name, context, preparing)) then return true end
		end
	end
	return false
end

function Plan:run(stage, context, pass, frame)
	local callbacks = self.stages[stage]
	if not callbacks then return end
	for _, node in ipairs(callbacks) do
		if not node.ready or node.ready(context) then node.execute(context, pass, frame) end
	end
end

return M
