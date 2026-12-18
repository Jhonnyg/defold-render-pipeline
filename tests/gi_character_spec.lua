-- Run from the checkout root with LuaJIT.
local character = require("drp.features.gi.character")
local joint_calls = 0
local scale = 2
local function vec(x,y,z,w)
    return setmetatable({x=x,y=y,z=z,w=w}, {
        __add=function(a,b) return {x=a.x+b.x,y=a.y+b.y,z=a.z+b.z} end,
        __sub=function(a,b) return {x=a.x-b.x,y=a.y-b.y,z=a.z-b.z} end,
    })
end
vmath = {
    vector4=vec, mul_per_elem=function(a,b) return vec(a.x*b.x,a.y*b.y,a.z*b.z) end,
    rotate=function(q,v) assert(q==90); return vec(-v.y,v.x,v.z) end,
    length=function(v) return math.sqrt(v.x^2+v.y^2+v.z^2) end,
}
msg = {url=function(s,p) return {socket=s,path=p or "root"} end}
model = {get_go=function(_,name) joint_calls=joint_calls+1; return name end}
go = {
    get_world_position=function() return vec(1,2,3) end,
    get_world_scale=function(id)
        local k = id=="arm" and scale or 2
        return vec(k,k,k)
    end,
    get_world_rotation=function() return 90 end,
}

local rig = {far=1,extent=2,bones={
    {name="core",offset=vec(1,0,0),radius=3,coarse=5,reach=9},
    {name="arm",offset=vec(0,1,0),radius=4,coarse=0,reach=8},
}}
local function rejects(change)
    local bad={far=rig.far,extent=rig.extent,bones=rig.bones}
    for key,value in pairs(change) do bad[key]=value end
    assert(not pcall(character.bind,"#skin",bad,11,vec(1,0,0,1)))
end
rejects({far=1.5})
rejects({extent=math.huge})
rejects({bones={{name="core",offset=vec(0,0,0),radius=1,coarse=0,reach=2}}})
local instance=character.bind("#skin",rig,11,vec(1,0,0,1),2,4)
for i=0,20 do
    local actors={}
    local count,blend=character.append(instance,actors,vec(1,2,11+i*.4))
    assert(count==#actors and count==(i==20 and 1 or 2))
    if i==0 then assert(blend==1) elseif i==10 then assert(blend==.5) elseif i==20 then assert(blend==0) end
    local core=actors[1]
    assert(core.sphere.x==1 and core.sphere.y==4 and core.owner==11 and core.skinned and core.reach==18)
    local area=0
    for _,a in ipairs(actors) do area=area+a.weight*a.sphere.w^2 end
    assert(math.abs(area-100)<1e-6)
end
assert(joint_calls==2)
local budget={1,2,3,4,5,6,7}
assert(character.append(instance,budget,nil,1)==1 and budget[8].sphere.w==10)
assert(character.append(instance,budget,nil,1)==0 and #budget==8)
scale=0
local existing={1,2}
assert(character.append(instance,existing,nil,1)==0 and #existing==2)
print("Character GI fit transforms, distance fade, budget and projected area passed")
