#ifndef DRP_CLUSTER_LIGHTS_GLSL
#define DRP_CLUSTER_LIGHTS_GLSL

#ifdef DRP_CLUSTER_ASSIGN
layout(std430, set = 2, binding = 3) buffer ClusterLightIndicesBuffer
#else
layout(std430, set = 2, binding = 3) readonly buffer ClusterLightIndicesBuffer
#endif
{
    uint cluster_light_indices[];
};

// Binding 3 stores world-space lights, optional shadow records, then compact
// indices. The metadata offsets already include the prefix. This keeps the
// existing six-binding requirement even on devices without another SSBO.
const uint DRP_LIGHT_WORDS = 12u;

struct DrpLocalLight
{
    vec4 position_range;
    vec4 direction_angle;
    vec4 radiance_inner;
};

vec4 drp_read_light_vector(uint i)
{
    return uintBitsToFloat(uvec4(cluster_light_indices[i], cluster_light_indices[i + 1u],
        cluster_light_indices[i + 2u], cluster_light_indices[i + 3u]));
}

DrpLocalLight drp_read_light(uint id)
{
    uint i = DRP_LIGHT_WORDS * (id - uint(DRP_CLUSTER_LIGHT_CAPACITY));
    return DrpLocalLight(drp_read_light_vector(i), drp_read_light_vector(i + 4u),
        drp_read_light_vector(i + 8u));
}
#endif
