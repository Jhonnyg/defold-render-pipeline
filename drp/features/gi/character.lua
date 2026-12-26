-- Bone offsets and radii are local to the joint. See the rig format in README.md.
-- Resolve names once. Each character must use its own positive owner id.
local M = {}
local MAX_PROXIES = require("drp.features.gi.config").max_proxies

local function positive(n)
    return type(n) == "number" and n > 0 and n < math.huge
end

function M.bind(component, rig, owner, albedo, near, far)
    near, far = near or 3.75, far or 7
    assert(near >= 0 and far > near and far < math.huge, "expected increasing GI distances in character heights")
    assert(owner and owner > 0 and owner <= 16777216 and owner == math.floor(owner), "invalid GI owner")
    assert(positive(rig.extent) and positive(rig.far) and rig.far == math.floor(rig.far)
        and rig.far <= #rig.bones and #rig.bones <= MAX_PROXIES, "invalid GI rig size")
    local url = msg.url(component)
    local joints = {}
    for i, bone in ipairs(rig.bones) do
        assert(bone.name and bone.offset and positive(bone.radius) and positive(bone.reach)
            and (i > rig.far or positive(bone.coarse)), "invalid GI bone " .. i)
        joints[i] = assert(model.get_go(url, bone.name), "missing GI bone " .. bone.name)
    end
    return {root = msg.url(url.socket, url.path, nil), joints = joints, rig = rig,
            owner = owner, albedo = albedo, near = near, far = far}
end

local function scale(s)
    return math.max(math.abs(s.x), math.abs(s.y), math.abs(s.z))
end

-- Use the root, so running or waving a hand cannot toggle the detail level.
function M.detail(actor, eye)
    local extent = actor.rig.extent * scale(go.get_world_scale(actor.root))
    if extent == 0 then return 0 end
    local distance = vmath.length(eye - go.get_world_position(actor.root)) / extent
    local t = math.max(0, math.min(1, (actor.far - distance) / (actor.far - actor.near)))
    return t * t * (3 - 2 * t)
end

-- Append a complete rig or leave the list unchanged. Append priority actors
-- first. A detail override of 0 or 1 forces the distant or close fit.
function M.append(actor, list, eye, detail)
    local rig = actor.rig
    local available = MAX_PROXIES - #list
    if available < rig.far then return 0, "GI proxy budget exhausted" end
    detail = detail or M.detail(actor, eye)
    assert(detail >= 0 and detail <= 1, "invalid GI detail")
    if available < #rig.bones then detail = 0 end
    local count = detail > 0 and #rig.bones or rig.far
    for i = 1, count do
        local joint, bone = actor.joints[i], rig.bones[i]
        local s = go.get_world_scale(joint)
        local k = scale(s)
        if k == 0 then
            -- A collapsed bone must not invalidate the other actors' message.
            for j = 1, i - 1 do list[#list] = nil end
            return 0, "zero scale GI joint"
        end
        local p = go.get_world_position(joint) +
            vmath.rotate(go.get_world_rotation(joint), vmath.mul_per_elem(s, bone.offset))
        local radius, weight = bone.radius, 1
        if i <= rig.far then
            -- Transfer projected area to the surviving spheres as limbs fade.
            radius = math.sqrt(detail * radius^2 + (1 - detail) * bone.coarse^2)
        else
            weight = detail
        end
        list[#list+1] = {sphere = vmath.vector4(p.x, p.y, p.z, k * radius),
            reach = k * bone.reach, weight = weight, skinned = true, owner = actor.owner, albedo = actor.albedo,
            emission = actor.emission}
    end
    return count, detail
end

return M
