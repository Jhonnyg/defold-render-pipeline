local atlas = require("drp.features.shadows.atlas")
local scheduler = require("drp.features.shadows.scheduler")
local views = require("drp.features.shadows.views")

-- For standalone Lua, use a camera looking along -Z. Only the cascade
-- test unprojects corners. Local-light tests compare projection scales,
-- pose changes and residency, not rotated cube-face orientations.
local function math_stub()
	local vector, matrix = {}, {}
	local function vec(x, y, z, w)
		return setmetatable({x=x or 0, y=y or 0, z=z or 0, w=w}, vector)
	end
	function vector.__add(a,b) return vec(a.x+b.x, a.y+b.y, a.z+b.z) end
	function vector.__sub(a,b) return vec(a.x-b.x, a.y-b.y, a.z-b.z) end
	function vector.__mul(a,b) return vec(a.x*b, a.y*b, a.z*b) end
	function vector.__div(a,b) return a * (1/b) end
	local function length_sqr(v) return v.x^2 + v.y^2 + v.z^2 end
	local function length(v) return math.sqrt(length_sqr(v)) end

	local function mat(x,y,z,scale,near,far)
		return setmetatable({m03=x, m13=y, m23=z, m00=scale, near=near, far=far}, matrix)
	end
	function matrix.__eq(a,b)
		return a.m03 == b.m03 and a.m13 == b.m13 and a.m23 == b.m23
			and a.m00 == b.m00 and a.near == b.near and a.far == b.far
	end
	function matrix.__mul(a,b)
		if b.w then return vec(b.x + a.m03, b.y + a.m13, b.z + a.m23, b.w) end
		return mat(a.m03+b.m03, a.m13+b.m13, a.m23+b.m23, a.m00*b.m00)
	end
	local function inverse(a)
		if a.near then
			return setmetatable({}, { __mul = function(_,p)
				return vec(p.x / a.m00, p.y / a.m00, -a.near-(p.z+1)*(a.far-a.near)/2, 1)
			end })
		end
		return mat(-a.m03,-a.m13,-a.m23,1)
	end
	return {
		vector4=vec, vector3=vec, length=length, length_sqr=length_sqr, inv=inverse,
		normalize=function(a) return a/length(a) end,
		matrix4=function(a) return mat(a.m03,a.m13,a.m23,a.m00) end,
		matrix4_translation=function(v) return mat(v.x,v.y,v.z,1) end,
		matrix4_look_at=function(p) return mat(-p.x,-p.y,-p.z,1) end,
		matrix4_perspective=function(fov,_,near,far) return mat(0,0,0,1/math.tan(fov/2),near,far) end,
		matrix4_orthographic=function(_,right,_,_,near,far) return mat(0,0,0,1/right,near,far) end,
	}
end

local function run()
	local saved = vmath
	_G.vmath = saved or math_stub()
	local config = {
		local_capacity=64, directional_capacity=4, max_shadowed_local_lights=12,
		max_shadowed_directional_lights=2, directional_cascades=4, max_updates_per_frame=64,
		tile_size=256, directional_tile_size=1024, distance=80, caster_distance=100,
		max_filter_radius=12, split_lambda=0.6, cascade_blend=0.1,
	}
	local camera = { near=1, far=100, projection=vmath.matrix4_orthographic(-4,4,-4,4,1,100),
		view=vmath.matrix4_translation(vmath.vector3()) }
	local function light(id,kind)
		return {id=id, type=kind, priority=0, position={0,0,0}, direction={0,0,-1},
			range=20, outer_cone=math.pi/2}
	end
	local plan = scheduler.new(config)
	local function frame(lights, revision)
		local calls, seen = 0, { [true]={}, [false]={} }
		local jobs, stats = plan:plan(lights, camera, revision or 1, function(item,tile,sun)
			assert(item.matrix and item.scale > 0 and item.near > 0 and item.far > item.near)
			assert(tile >= 1 and tile <= (sun and config.directional_capacity or config.local_capacity))
			calls = calls + 1
		end)
		assert(stats.updated_views == calls and calls <= config.max_updates_per_frame)
		local count = 0
		for _, job in ipairs(jobs) do
			local pool = seen[job.directional]
			assert(#job.tiles == #job.items)
			for _, tile in ipairs(job.tiles) do
				assert(not pool[tile])
				pool[tile], count = job.light.id, count + 1
			end
		end
		assert(count == stats.updated_views + stats.cached_views)
		return jobs, stats
	end

	local a, b = light("a",1), light("b",1)
	local spot, other = light("c",2), light("d",2)
	local sun, sun2 = light("sun",0), light("sun2",0)
	local jobs, stats = frame({sun, spot, a, other})
	assert(#jobs == 4 and stats.updated_views == 12)
	assert(math.abs(jobs[1].items[1].scale - 2/248) < 1e-6) -- point guard
	assert(math.abs(jobs[2].items[1].scale - 2/228) < 1e-6) -- spot guard
	-- Only admitted points consume soft-filter slots. PCF retains the narrow
	-- overlap. Switching priority changes the projection of all six faces.
	config.level, config.max_pcss_point_lights = 3, 1
	a.cache, b.cache, a.normal_bias, b.normal_bias = true, true, .6, .6
	jobs,stats = frame({b, a, spot})
	assert(stats.pcss_points == 1 and jobs[1].level == 3 and jobs[2].level == 2 and jobs[3].level == 3)
	assert(math.abs(jobs[1].items[1].scale - 2/222) < 1e-6)
	assert(math.abs(jobs[2].items[1].scale - 2/248) < 1e-6)
	if saved then
		-- Real Defold matrices. Check the three-way seam at each corner
		-- of every face, including the outer edge of the blend.
		for i, item in ipairs(jobs[1].items) do
			local axis = math.floor((i - 1) / 2)
			for _, x in ipairs({-1, 1}) do for _, y in ipairs({-1, 1}) do
				local d = {}
				d[axis + 1] = (i % 2 == 1 and 1 or -1) / (1 + 2 * item.scale)
				d[(axis + 1) % 3 + 1], d[(axis + 2) % 3 + 1] = x, y
				local q = item.matrix * vmath.vector4(d[1], d[2], d[3], 1)
				local margin = (1 - math.max(math.abs(q.x), math.abs(q.y)) / q.w) * (config.tile_size - 2) * 0.5
				assert(q.w > 0 and margin >= config.max_filter_radius + 1)
			end end
		end
	end
	jobs,stats = frame({a,b})
	assert(stats.cached_views == 12 and stats.pcss_points == 1)
	b.priority = 1
	jobs,stats = frame({a,b})
	assert(jobs[1].light == b and jobs[1].level == 3 and stats.updated_views == 12)
	config.max_pcss_point_lights = 0
	jobs,stats = frame({a,b})
	assert(stats.pcss_points == 0 and stats.updated_views == 6 and stats.cached_views == 6)
	-- Move a point and a spot around a stationary cached cube. The very
	-- first callback needs all seven dirty tile IDs, excluding the other six.
	spot.cache = true
	frame({a, b, spot})
	a.position[1], spot.position[1] = 2, 3
	local cleared, count = {}, 0
	jobs,stats = plan:plan({a, b, spot}, camera, 1, function(_, tile, directional, first, dirty)
		assert(not directional and first == (count == 0))
		if first then
			assert(#dirty == 7)
			for _, id in ipairs(dirty) do cleared[id] = true end
		end
		assert(cleared[tile])
		cleared[tile], count = nil, count + 1
	end)
	assert(count == 7 and stats.cached_views == 6 and not next(cleared))
	a.position[1], spot.position[1], spot.cache = 0, 0, false
	config.level, b.priority, a.cache, b.cache = 2, 0, false, false
	local x,y = atlas.viewport(10,2048,256)
	assert(x == 256 and y == 256)

	-- Each sun consumes one tile per cascade. A smaller request releases
	-- old tiles before the next allocation, even with reordered priorities.
	jobs,stats = frame({sun, sun2})
	assert(#jobs == 1 and stats.dropped_lights == 1)
	local splits = jobs[1].splits
	assert(splits[1] > camera.near and splits[4] == config.distance)
	for i=2,4 do assert(splits[i] > splits[i-1]) end
	config.directional_cascades = 2
	sun2.priority = 1
	jobs,stats = frame({sun,sun2})
	assert(#jobs == 2 and stats.updated_views == 4)

	-- Camera motion can reuse an existing static map while its guarded
	-- interior still contains the entire new slice.
	sun.cache = true
	jobs = frame({sun})
	local texel = jobs[1].items[1].scale
	camera.view = vmath.matrix4_translation(vmath.vector3(texel*.25,0,0))
	jobs,stats = frame({sun})
	assert(stats.cached_views == 2)
	camera.view = vmath.matrix4_translation(vmath.vector3(texel*2,0,0))
	jobs,stats = frame({sun})
	assert(stats.cached_views == 2)
	local far = jobs[1].items[2]
	-- A 9-unit pan pushes the first orthographic slice beyond the map.
	-- The far slice still fits. Only one view should consume the budget.
	config.max_updates_per_frame = 1
	camera.view = vmath.matrix4_translation(vmath.vector3(9,0,0))
	jobs,stats = frame({sun})
	assert(stats.updated_views == 1 and stats.cached_views == 1 and #jobs == 1)
	assert(jobs[1].items[2] == far and jobs[1].keep[2] and not jobs[1].keep[1])
	-- A cut cannot publish one valid and one stale cascade.
	camera.view = vmath.matrix4_translation(vmath.vector3(100,0,0))
	jobs,stats = frame({sun})
	assert(#jobs == 0 and stats.deferred_views == 2 and stats.updated_views == 0)
	config.max_updates_per_frame = 64
	jobs,stats = frame({sun})
	assert(stats.updated_views == 2 and stats.cached_views == 0)
	jobs,stats = frame({sun}, 2)
	assert(stats.updated_views == 2 and stats.cached_views == 0)
	assert(not views.directional(sun,{near=0,far=1},config))

	local points = {}
	for i=1,12 do points[i] = light(tostring(i),1) end
	jobs,stats = frame(points)
	assert(#jobs == 10 and stats.updated_views == 60 and stats.dropped_lights == 2)
	config.max_updates_per_frame = 6
	for i=1,4 do
		jobs,stats = frame(i%2==0 and {a,b} or {b,a})
		assert(#jobs == 1 and jobs[1].light == a and stats.deferred_views == 6)
	end
	b.priority = 2
	assert(frame({a,b})[1].light == b)
	config.max_shadowed_local_lights, config.max_updates_per_frame = 1, 4
	jobs,stats = frame({b,spot})
	assert(#jobs == 1 and jobs[1].light == spot and stats.deferred_views == 6)

	-- Moving one light doesn't evict a valid map. Reindexing does not
	-- change the stable ID. A changed geometry revision invalidates both.
	config.max_shadowed_local_lights = 2
	spot.cache, other.cache = true, true
	jobs = frame({spot,other})
	local tile = jobs[1].tiles[1]
	other.priority, spot.index, other.index = 9, 87, 42
	other.position[1] = 3
	jobs,stats = frame({other,spot})
	assert(stats.cached_views == 1 and stats.updated_views == 1)
	assert(jobs[2].tiles[1] == tile and jobs[2].light.index == 87)
	config.max_updates_per_frame = 0
	jobs,stats = frame({spot,other})
	assert(#jobs == 2 and stats.cached_views == 2)
	other.position[1] = 4
	jobs,stats = frame({spot,other})
	assert(#jobs == 1 and jobs[1].light == spot and stats.deferred_views == 1)
	jobs,stats = frame({spot,other},2)
	assert(#jobs == 0 and stats.deferred_views == 2)
	config.max_updates_per_frame = 6
	other.outer_cone = 0
	jobs,stats = frame({spot,other},2)
	assert(#jobs == 1 and stats.updated_views == 1 and stats.dropped_lights == 1)

	-- An exception during the last point face must never cache a partial cube.
	a.cache = true
	local n = 0
	assert(not pcall(function() plan:plan({a},camera,2,function()
		n = n + 1
		if n == 6 then error("draw failed") end
	end) end))
	assert(n == 6)
	jobs,stats = frame({a},2)
	assert(stats.updated_views == 6)
	frame({})
	assert(next(plan.cache) == nil and next(plan.locals.owners) == nil)
	_G.vmath = saved
	return true
end

return { run=run }
