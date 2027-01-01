-- The first records in binding 3 hold the supplementary Forward+ lights.
-- direction_angle.w distinguishes directional (-1), point (0) and spot (>0).
local first = require("drp.features.clustered.config").shader_light_capacity
local M = { data = "", count = 0, stride = 48, shadows = {}, revision = 0 }

function M.invalidate_shadows()
	M.revision = M.revision + 1
	return true
end

local function finite(n)
	return type(n) == "number" and n >= -3.4028234e38 and n <= 3.4028234e38
end

local function vector(v)
	return v and finite(v.x) and finite(v.y) and finite(v.z)
end

-- Copy only the light data needed for shadow projection. Callers may reuse
-- and change input vectors without affecting the published GPU snapshot.
local function add_shadow(list, seen, light, k, kind, x, y, z)
	local s = light.shadow
	if not s then return end
	if s == true then s = {} end
	assert(type(s) == "table", "expected shadow options at light " .. k)
	assert(kind ~= 2 or light.outer_angle < math.pi, "shadowed spot cone must be less than pi")
	local key = light.id
	assert((type(key) == "string" and key ~= "") or finite(key),
		"shadowed lights need a stable string or numeric id at light " .. k)
	local id = type(key) .. ":" .. tostring(key)
	assert(not seen[id], "duplicate shadow light id " .. id)
	seen[id] = true
	local function option(name, default, lo, hi)
		local n = s[name]
		if n == nil then return default end
		assert(finite(n) and n >= lo and n <= hi, "invalid " .. name .. " at light " .. k)
		return n
	end
	assert(s.cache == nil or type(s.cache) == "boolean", "expected a boolean shadow cache flag")
	local p = light.position
	list[#list + 1] = {
		index = first + k - 1, id = id, type = kind,
		position = kind == 0 and { 0, 0, 0 } or { p.x, p.y, p.z },
		direction = { x, y, z }, range = light.range, outer_cone = light.outer_angle,
		priority = option("priority", 0, -100000, 100000), cache = s.cache == true,
		bias = option("bias", 0.35, 0, 8), normal_bias = option("normal_bias", 0.6, 0, 8),
		angular_diameter = option("angular_diameter", 0.53, 0, 90),
		source_radius = option("source_radius", 0.05, 0, 10000),
	}
end

local function encode(records)
	assert(type(records) == "table", "expected an array of clustered lights")
	local n = #records
	if n == 0 then return "", 0, {} end
	local shadows, seen = {}, {}
	-- cluster_limits.z transports the exact count as a float.
	assert(n <= 16777215, "too many clustered lights")
	local stream = hash("drp_lights")
	local b = buffer.create(n * 3, {{name = stream, type = buffer.VALUE_TYPE_FLOAT32, count = 4}})
	local t = buffer.get_stream(b, stream)
	for k = 1, n do
		local light = records[k]
		local p, c, d = light.position, light.color, light.direction
		local power = light.intensity or 1
		local sun = light.type == "directional"
		assert(vector(c) and finite(power) and power >= 0 and
			((sun and vector(d)) or (not sun and vector(p) and finite(light.range) and light.range > 0)), "invalid position, color, intensity or range at light " .. k)
		assert(c.x >= 0 and c.y >= 0 and c.z >= 0 and finite(math.max(c.x,c.y,c.z) * power),
			"invalid radiance at light " .. k)
		local x, y, z, outer, inner = 0, 0, 0, 0, 1
		if d then
			assert(vector(d), "invalid direction at light " .. k)
			local length = math.sqrt(d.x*d.x + d.y*d.y + d.z*d.z)
			assert(length > 0, "zero direction at light " .. k)
			x, y, z = d.x / length, d.y / length, d.z / length
			if sun then
				outer = -1
			else
				local a, b = light.inner_angle or 0, light.outer_angle
				assert(finite(a) and finite(b) and a >= 0 and a <= b and b > 0 and b <= math.pi,
					"invalid spot cone at light " .. k)
				outer, inner = b * 0.5, math.cos(a * 0.5)
			end
		end
		local i = (k - 1) * 12 + 1
		add_shadow(shadows, seen, light, k, sun and 0 or (d and 2 or 1), x, y, z)
		if sun then
			t[i], t[i+1], t[i+2], t[i+3] = 0, 0, 0, 0
		else
			t[i], t[i+1], t[i+2], t[i+3] = p.x, p.y, p.z, light.range
		end
		t[i+4], t[i+5], t[i+6], t[i+7] = x, y, z, outer
		t[i+8], t[i+9], t[i+10], t[i+11] = c.x * power, c.y * power, c.z * power, inner
	end
	return buffer.get_bytes(b, stream), n, shadows
end

function M.set(records)
	-- A malformed replacement must leave the previous scene intact.
	local ok, data, count, shadows = pcall(encode, records)
	if not ok then return nil, tostring(data) end
	M.data, M.count, M.shadows = data, count, shadows
	return true
end

return M
