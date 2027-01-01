local M = {}

local function finite(n)
	return type(n) == "number" and n == n and math.abs(n) < math.huge
end

local function vector(v)
	if v and finite(v[1]) and finite(v[2]) and finite(v[3]) then
		return vmath.vector3(v[1], v[2], v[3])
	end
end

local function direction(v)
	local d = vector(v)
	if d and vmath.length_sqr(d) > 1e-6 then return vmath.normalize(d) end
end

local function look(position, axis, up)
	up = up or (math.abs(axis.y) > 0.95 and vmath.vector3(1, 0, 0) or vmath.vector3(0, 1, 0))
	return vmath.matrix4_look_at(position, position + axis, up)
end

local function view(matrix, projection, near, far, pixels)
	return {
		view = matrix,
		projection = projection,
		matrix = projection * matrix,
		near = near,
		far = far,
		-- World units per usable texel. For perspective maps this is the
		-- scale at unit depth, multiplied by receiver depth in the shader.
		scale = 2 / (pixels * projection.m00),
	}
end

-- Keep taps on the same projection near cone, face and cascade boundaries.
-- Exclude the cleared atlas border before accounting for the filter footprint.
local function padding(pixels, guard)
	-- Reserve at least the 3x3 PCF footprint, including its rounding margin.
	return pixels / math.max(1, pixels - 2 * math.max(3, guard))
end

-- Keep cube-face order in sync with the shader's dominant axis selection.
local faces = {
	{{ 1, 0, 0 }, { 0,-1, 0 }},
	{{-1, 0, 0 }, { 0,-1, 0 }},
	{{ 0, 1, 0 }, { 0, 0, 1 }},
	{{ 0,-1, 0 }, { 0, 0,-1 }},
	{{ 0, 0, 1 }, { 0,-1, 0 }},
	{{ 0, 0,-1 }, { 0,-1, 0 }},
}

function M.local_light(light, config, level)
	local far = light.range
	local position = vector(light.position)
	if not finite(far) or far <= 0.02 or not position then return end
	local near = math.min(0.05, far * 0.01)
	local pixels = config.tile_size - 2

	if light.type == 2 then
		local axis, cone = direction(light.direction), light.outer_cone
		if not axis or not finite(cone) or cone <= 0 or cone >= math.pi then return end
		-- Light data uses the full outer angle. Widen only the projection,
		-- preserving attenuation and the authored light cone.
		local half_extent = math.tan(cone * 0.5) * padding(pixels, config.max_filter_radius + 1)
		local projection = vmath.matrix4_perspective(2 * math.atan(half_extent), 1, near, far)
		return { view(look(position, axis), projection, near, far, pixels) }
	end
	if light.type ~= 1 then return end

	-- Adjacent faces overlap. Keep the entire PCSS search and a narrow
	-- seam blend inside both tiles, even with a normal offset.
	local guard = 3
	if (level or config.level or 0) >= 3 then
		guard = config.max_filter_radius + 3 + math.ceil(light.normal_bias or 0)
	end
	local projection = vmath.matrix4_perspective(2 * math.atan(padding(pixels, guard)), 1, near, far)
	local result = {}
	for i, face in ipairs(faces) do
		local matrix = look(position, vector(face[1]), vector(face[2]))
		result[i] = view(matrix, projection, near, far, pixels)
	end
	return result
end

local function point(inverse, x, y, z)
	local p = inverse * vmath.vector4(x, y, z, 1)
	if p.w == 0 then return end
	return vmath.vector3(p.x / p.w, p.y / p.w, p.z / p.w)
end

local function snap(value, step)
	return math.floor(value / step + 0.5) * step
end

-- A sphere fitted around a frustum slice generally has room to spare. Retain
-- its world-space shadow grid until a corner of the new slice needs that room.
-- The slice includes the cascade overlap. Reserve the entire filter footprint
-- in XY and the full upstream caster extrusion in Z.
local function covers(old, basis, projection, corners, to_light, radius, guard, caster_distance)
	if not old or old.basis ~= basis or old.projection ~= projection then return false end
	local limit = radius - guard * old.scale
	for _, p in ipairs(corners) do
		local q = to_light * vmath.vector4(p.x, p.y, p.z, 1)
		local depth = -(q.z + old.view.m23)
		if math.abs(q.x + old.view.m03) > limit or math.abs(q.y + old.view.m13) > limit
			or depth < old.near + caster_distance or depth > old.far then
			return false
		end
	end
	return true
end

function M.directional(light, camera, config, cached)
	local axis = direction(light.direction)
	if not axis or not camera or not camera.projection or not camera.view
		or not finite(camera.near) or not finite(camera.far) then return end
	local near, far = camera.near, math.min(camera.far, config.distance)
	if near <= 0 or far <= near then return end

	-- Use the unjittered camera, not TAA's per-frame scene projection. Fit in
	-- view space so camera translations cannot change a cascade's resolution.
	-- A second point at NDC z=0 avoids dividing by a near-zero w at a distant
	-- far plane. Interpolation by view depth works for orthographic cameras too.
	local inverse = vmath.inv(camera.projection)
	local origins, rays = {}, {}
	for i, xy in ipairs({ {-1,-1}, {1,-1}, {-1,1}, {1,1} }) do
		local a = point(inverse, xy[1], xy[2], -1)
		local b = point(inverse, xy[1], xy[2], 0)
		if not a or not b or not (a.z > b.z) then return end
		rays[i] = (b - a) / (a.z - b.z)
		origins[i] = a + rays[i] * a.z
	end

	local basis = look(vmath.vector3(), axis)
	local to_light = basis * vmath.inv(camera.view)
	local pixels = config.directional_tile_size - 2
	local splits, result = {}, {}
	local previous, overlap = near, 0
	for i = 1, config.directional_cascades do
		local t = i / config.directional_cascades
		local split = config.split_lambda * near * (far / near)^t
			+ (1 - config.split_lambda) * (near + (far - near) * t)
		splits[i] = split

		local corners, center = {}, vmath.vector3()
		for j = 1, 4 do
			local a = origins[j] + rays[j] * (previous - overlap)
			local b = origins[j] + rays[j] * split
			corners[j], corners[j + 4] = a, b
			center = center + (a + b) / 8
		end
		overlap = (split - previous) * config.cascade_blend
		previous = split

		local radius = 0
		for _, p in ipairs(corners) do
			radius = math.max(radius, vmath.length(p - center))
		end
		if not finite(radius) or radius <= 0 then return end
		-- Leave space for the full filter and the half-texel snapping error.
		radius = math.ceil(radius * 16) / 16 * padding(pixels, config.max_filter_radius + 1)
		local texel = 2 * radius / pixels
		local c = to_light * vmath.vector4(center.x, center.y, center.z, 1)
		local matrix = vmath.matrix4(basis)
		matrix.m03 = -snap(c.x, texel)
		matrix.m13 = -snap(c.y, texel)
		-- Extend only towards the light for off-camera casters. Snap the
		-- depth origin too so a sub-texel pan can reuse the entire map.
		local depth = 2 * radius + config.caster_distance + 0.01
		matrix.m23 = -snap(c.z, texel) - (radius + config.caster_distance + 0.01)
		local projection = vmath.matrix4_orthographic(-radius, radius, -radius, radius, 0.01, depth)
		local old = cached and cached[i]
		local guard = math.max(3, config.max_filter_radius + 1) + (light.normal_bias or 0)
		if covers(old, basis, projection, corners, to_light, radius, guard, config.caster_distance) then
			result[i] = old
		else
			result[i] = view(matrix, projection, 0.01, depth, pixels)
			result[i].basis = basis
		end
	end
	return result, splits
end

return M
