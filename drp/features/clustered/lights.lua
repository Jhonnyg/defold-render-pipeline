-- Scene-local point and spot lights for Forward+. The engine still owns
-- LightBuffer and shadow selection. These records only feed direct lighting.
local M = { data = "", count = 0, stride = 48 }

local function finite(n)
	return type(n) == "number" and n >= -3.4028234e38 and n <= 3.4028234e38
end

local function vector(v)
	return v and finite(v.x) and finite(v.y) and finite(v.z)
end

local function encode(records)
	assert(type(records) == "table", "expected an array of clustered lights")
	local n = #records
	if n == 0 then return "", 0 end
	-- cluster_limits.z transports the exact count as a float.
	assert(n <= 16777215, "too many clustered lights")
	local stream = hash("drp_lights")
	local b = buffer.create(n * 3, {{name = stream, type = buffer.VALUE_TYPE_FLOAT32, count = 4}})
	local t = buffer.get_stream(b, stream)
	for k = 1, n do
		local light = records[k]
		local p, c, d = light.position, light.color, light.direction
		local power = light.intensity or 1
		assert(vector(p) and vector(c) and finite(power) and power >= 0
			and finite(light.range) and light.range > 0, "invalid position, color, intensity or range at light " .. k)
		assert(c.x >= 0 and c.y >= 0 and c.z >= 0 and finite(math.max(c.x,c.y,c.z) * power),
			"invalid radiance at light " .. k)
		local x, y, z, outer, inner = 0, 0, 0, 0, 1
		if d then
			local a, b = light.inner_angle or 0, light.outer_angle
			assert(vector(d) and finite(a) and finite(b) and a >= 0 and a <= b
				and b > 0 and b <= math.pi, "invalid spot cone at light " .. k)
			local length = math.sqrt(d.x*d.x + d.y*d.y + d.z*d.z)
			assert(length > 0, "zero direction at light " .. k)
			x, y, z = d.x / length, d.y / length, d.z / length
			outer, inner = b * 0.5, math.cos(a * 0.5)
		end
		local i = (k - 1) * 12 + 1
		t[i], t[i+1], t[i+2], t[i+3] = p.x, p.y, p.z, light.range
		t[i+4], t[i+5], t[i+6], t[i+7] = x, y, z, outer
		t[i+8], t[i+9], t[i+10], t[i+11] = c.x * power, c.y * power, c.z * power, inner
	end
	return buffer.get_bytes(b, stream), n
end

function M.set(records)
	-- A malformed replacement must leave the previous scene intact.
	local ok, data, count = pcall(encode, records)
	if not ok then return nil, tostring(data) end
	M.data, M.count = data, count
	return true
end

return M
