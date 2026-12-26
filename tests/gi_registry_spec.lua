-- Run with LuaJIT from the project root.
local gi = require("drp.gi")
local vector = {}
local function vec(x,y,z,w)
    return setmetatable({x=x,y=y or x,z=z or x,w=w},vector)
end
function vector.__add(a,b) return vec(a.x+b.x,a.y+b.y,a.z+b.z) end
function vector.__sub(a,b) return vec(a.x-b.x,a.y-b.y,a.z-b.z) end
function vector.__mul(a,k) return vec(a.x*k,a.y*k,a.z*k) end
vmath = {
    vector3=function(x) return vec(x or 0) end,vector4=vec,
    mul_per_elem=function(a,b) return vec(a.x*b.x,a.y*b.y,a.z*b.z) end,
    rotate=function(q,v) return vec(-v.y,v.x,v.z) end,
    length_sqr=function(v) return v.x^2+v.y^2+v.z^2 end,
    length=function(v) return math.sqrt(vmath.length_sqr(v)) end,
}
local urls, positions, sent = {}, {}, {}
local reported_waiting = 0
msg = {
    url=function(s,p)
        if p then return p end
        if type(s)=="table" then return s end
        urls[s]=urls[s] or {socket="main",path=s}
        return urls[s]
    end,
    post=function(target,id,data)
        assert(target=="@render:" and id=="gi_proxies" and #data.actors<=8)
        reported_waiting=data.waiting or 0
        sent[#sent+1]=data.actors
    end,
}
model = {
    get_aabb=function() return {min=vec(-1,0,-1),max=vec(1,2,1)} end,
    get_go=function(_,name) return name end,
}
go = {
    exists=function(id) return positions[id]~=nil end,
    get_world_position=function(id) return positions[id] or vec(0) end,
    get_world_scale=function(id) return id=="box" and vec(2,3,1) or vec(1) end,
    get_world_rotation=function() return 90 end,
}
local function update(x,expected,waiting)
    local n,w=gi.update(vec(x,0,0))
    assert(n==expected and w==waiting and reported_waiting==waiting)
    return sent[#sent]
end
positions.box=vec(1,2,3)
assert(not pcall(gi.register,"box",{radius=0}))
assert(not pcall(gi.register,"box",{center=vec(math.huge)}))
assert(not pcall(gi.register,"box",{emission=vec(-1,0,0)}))
assert(not pcall(gi.register,"box",{emission=vec(1,math.huge,0)}))
assert(not pcall(gi.register,"box",{emission=vec(0,0,0/0)}))
local box=gi.register("box")
local a=update(0,1,0)[1]
assert(a.owner==1 and a.sphere.x==-2 and a.sphere.y==2 and a.sphere.w==3)
assert(a.emission==nil)
gi.register(box,{radius=.5,albedo=vec(1,0,0),emission=vec(6,.024,.006)})
local changed=update(0,1,0)[1]
assert(changed.owner==a.owner and changed.sphere.w==1.5 and changed.albedo.y==0)
assert(changed.emission.x==6 and changed.emission.y==.024 and changed.emission.z==.006)
positions.box=nil
assert(#update(0,0,0)==0)
gi.unregister(box)
update(0,0,0)
assert(#sent==3)
for i=1,10 do
    positions[i]=vec(i,0,0)
    gi.register(i,{radius=1})
end
assert(update(0,8,2)[8].sphere.x==8)
positions[9]=vec(7.9,0,0)
assert(update(0,8,2)[8].sphere.x==8)
gi.register(10,{radius=1,priority=1})
assert(update(0,8,2)[1].sphere.x==10)
gi.unregister(10)
assert(update(7.9,8,1)[1].sphere.x==7.9)
gi.clear()
assert(#sent[#sent]==0 and reported_waiting==0)
-- Keep room for a cheap rigid object behind eight expensive rigs.
local rig={far=3,extent=2,bones={}}
for i=1,4 do
    rig.bones[i]={name="joint"..i,offset=vec(0),coarse=1,radius=.75,reach=2}
end
for i=1,8 do gi.register(i,{rig=rig,emission=vec(0,2,0)}) end
gi.register(10,{radius=.1})
local actors=update(0,8,6)
assert(actors[4].skinned and actors[7].skinned and not actors[8].skinned)
assert(actors[4].emission.y==2 and actors[7].emission.y==2 and actors[8].emission==nil)
assert(update(100,7,6)[1].sphere.w==1)
gi.clear()
-- Unloading clears once, releases all entries and resets owner allocation.
local after=#sent
gi.clear()
update(0,0,0)
assert(#sent==after and #sent[after]==0)
gi.register(1,{radius=1})
assert(update(0,1,0)[1].owner==1)
gi.clear()
print("GI registration, bounds, priorities, hysteresis, lifetime and rig budgets passed")
