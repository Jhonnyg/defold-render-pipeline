local api = require("drp.drp")
local lights = require("drp.features.clustered.lights")
local metadata = require("drp.features.shadows.metadata")

-- Capture the float stream just before conversion to bytes. Shader addresses
-- are zero-based words, whereas Defold's buffer stream is one-based.
local function run()
	local old_hash, old_buffer, old_native = hash, buffer, drp_native
	local data, count, shadows, revision = lights.data, lights.count, lights.shadows, lights.revision
	local packed
	_G.hash = function(name) return name end
	_G.drp_native = nil
	_G.buffer = {
		VALUE_TYPE_FLOAT32 = 1,
		create = function(n, layout)
			assert(#layout == 1 and layout[1].type == 1)
			return { words=n * layout[1].count, stream=layout[1].name }
		end,
		get_stream = function(b, name) assert(name == b.stream) return b end,
		get_bytes = function(b, name)
			assert(name == b.stream and #b == b.words)
			for i=1,b.words do assert(type(b[i]) == "number") end
			packed = b
			return string.rep("x", b.words * 4)
		end,
	}
	local function expect(word, ...)
		for i=1,select("#", ...) do
			assert(packed[word + i] == select(i, ...), "unexpected float at word " .. (word + i - 1))
		end
	end

	local p, c = {x=2,y=3,z=4}, {x=1,y=0.5,z=0}
	local sun = {type="directional", color=c, intensity=2, direction={x=0,y=-2,z=0},
		id="sun", shadow={angular_diameter=1.2, priority=9, cache=true}}
	local plain = {position=p, range=4, color=c}
	local point = {position=p, range=10, color=c, id=1, shadow=true}
	local spot = {position=p, range=12, color=c, direction={x=0,y=0,z=-3}, inner_angle=.4,
		outer_angle=.8, id="1", shadow={bias=.2, normal_bias=.7, source_radius=.3}}
	assert(api.set_clustered_lights({sun, plain, point, spot, plain}))
	assert(lights.count == 5 and #lights.data == 5 * 48 and #lights.shadows == 3)
	expect(0, 0,0,0,0, 0,-1,0,-1, 2,1,0,1)
	expect(24, 2,3,4,10, 0,0,0,0, 1,.5,0,1)
	expect(36, 2,3,4,12, 0,0,-1,.4, 1,.5,0,math.cos(.2))
	local sun_map, point_map, spot_map = unpack(lights.shadows)
	assert(sun_map.type == 0 and sun_map.index == 64 and sun_map.priority == 9 and sun_map.cache)
	assert(point_map.type == 1 and point_map.index == 66 and not point_map.cache and point_map.id ~= spot_map.id)
	assert(spot_map.type == 2 and spot_map.index == 67 and spot_map.outer_cone == .8 and spot_map.direction[3] == -1)
	p.x = 100
	assert(point_map.position[1] == 2 and spot_map.position[1] == 2)

	-- Failed updates must not discard the current scene or its shadow requests.
	local snapshot = lights.data
	assert(not api.set_clustered_lights({point, point}))
	plain.shadow = true
	assert(not api.set_clustered_lights({plain}))
	plain.shadow = false
	for _, invalid in ipairs({{cache=1}, {priority=0/0}, {angular_diameter=91}, {source_radius=-1}}) do
		point.shadow = invalid
		assert(not api.set_clustered_lights({point}))
	end
	spot.outer_angle = math.pi
	assert(not api.set_clustered_lights({spot}))
	assert(lights.data == snapshot and lights.count == 5 and lights.shadows[3] == spot_map)

	local cfg = {directional_atlas_size=4096, directional_tile_size=2048,
		atlas_size=2048, tile_size=256, cascade_blend=.1, level=3, max_filter_radius=12}
	local matrix = {}
	for row=0,3 do
		for col=0,3 do matrix["m"..row..col] = 10*row + col end
	end
	local item = {matrix=matrix, near=.1, far=50, scale=.01}
	local native = {type=2, index=0, position={5,4,3}, source_radius=.2, bias=.3, normal_bias=.4}
	local jobs = {
		{light=sun_map, directional=true, items={item,item}, tiles={1,4}, splits={10,50}},
		{light=native, items={item}, tiles={2}},
		{light=spot_map, items={item}, tiles={11}},
	}
	local base = #lights.data / 4
	local bytes = metadata.pack(jobs, cfg, lights.count, base)
	local first = 64 + lights.count
	local second = first + 16 + 2*24
	local third = second + 16 + 24
	assert(#bytes == (third + 16 + 24)*4)
	-- The lookup uses compact IDs, including unshadowed and deferred lights.
	expect(0, base + second)
	for i=1,63 do expect(i, 0) end
	expect(64, base + first, 0, 0, base + third, 0)
	expect(first, 0,1,2,math.rad(1.2), .35,.6,.1,3, 10,50,0,0, 0,0,0,12)
	expect(second, 2,2,1,.2, .3,.4,.1,3, 0,0,0,0, 5,4,3,12)
	expect(third, 2,3,1,.3, .2,.7,.1,3, 0,0,0,0, 2,3,4,12)

	-- GLSL mat4 constructors take columns. Each tile has a one-pixel border.
	expect(first+16, 0,10,20,30, 1,11,21,31, 2,12,22,32, 3,13,23,33)
	expect(first+32, 1/4096,1/4096,2046/4096,1/4096)
	expect(first+32+24, 2049/4096,2049/4096,2046/4096,1/4096)
	expect(third+32, 513/2048,257/2048,254/2048,1/2048, .1,50,.01,0)

	assert(api.set_clustered_lights({plain, sun}))
	assert(lights.shadows[1].id == sun_map.id and lights.shadows[1].index == 65)
	assert(api.invalidate_shadows() and lights.revision == revision + 1)
	local called = false
	_G.drp_native = { invalidate_shadows = function() called = true return true end }
	assert(api.invalidate_shadows() and called and lights.revision == revision + 1)
	assert(api.set_clustered_lights({}))
	assert(lights.count == 0 and lights.data == "" and #lights.shadows == 0)
	lights.data, lights.count, lights.shadows, lights.revision = data, count, shadows, revision
	_G.hash, _G.buffer, _G.drp_native = old_hash, old_buffer, old_native
	return true
end

return { run=run }
