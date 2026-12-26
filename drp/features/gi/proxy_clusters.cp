#version 430
#include "/drp/shaders/cluster_geometry.glsl"
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/lighting.glsl"

// Use the same view-space boxes and X-major indexing as cluster_build.cp.
// One invocation owns one candidate list. Leave the light list and overflow counts alone.
layout(local_size_x=64) in;
struct ClusterBounds {
    vec4 minimum;
    vec4 maximum;
};
layout(std430,set=2,binding=0) readonly buffer ClusterBoundsBuffer { ClusterBounds cluster_bounds[]; };
layout(std430,set=2,binding=5) buffer ClusterOverflowBuffer { uint cluster_overflow[]; };
layout(std430,set=2,binding=8) readonly buffer TransferLight { vec4 light_data[]; };
layout(std140,set=0,binding=0) uniform GiProxyGrid {
    mat4 gi_proxy_view;
    vec4 gi_proxy_grid; // X, Y, Z, active spheres
};

void main()
{
    uvec3 grid = uvec3(gi_proxy_grid.xyz);
    uint xy = gl_GlobalInvocationID.x;
    uint stride = grid.x * grid.y;
    if (xy >= stride) return;
    uint cell = xy + stride * gl_WorkGroupID.y;
    ClusterBounds box = cluster_bounds[cell];
    float extent = uintBitsToFloat(graph[graph[31]]);
    // One word holds a four-bit count and up to eight three-bit slot
    // indices. Pack in ascending order to preserve accumulation order.
    uint slots = 0u, count = 0u;
    uint activeCount = uint(gi_proxy_grid.w);
    for (uint i = 0u; i < activeCount; ++i) {
        vec3 p = (gi_proxy_view * vec4(light_data[gi_actor_base(i)].xyz, 1.0)).xyz;
        // The analytic weight fades to zero at the baked contact range.
        // Round outwards to keep receivers exactly on a tile or slice edge.
        float margin = 0.001 * max(1.0, max(extent, abs(p.z)));
        if (sphere_aabb(p, extent + margin, box.minimum.xyz, box.maximum.xyz)) {
            slots |= i << (4u + 3u * count);
            ++count;
        }
    }
    cluster_overflow[stride * grid.z + cell] = slots | count;
}
