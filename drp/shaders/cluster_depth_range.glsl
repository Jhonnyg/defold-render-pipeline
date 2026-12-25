#ifndef DRP_CLUSTER_DEPTH_RANGE_GLSL
#define DRP_CLUSTER_DEPTH_RANGE_GLSL

// Shared fragment helper for the cluster depth-range prepass. Every visible
// fragment atomically expands the positive view-depth interval of its XY tile;
// cluster assignment later rejects logarithmic Z slices outside that interval.

#ifndef DEFOLD_PBR_INPUTS
in highp vec4 var_position;
#endif

uniform fs_drp_cluster_depth
{
    mat4 cluster_projection;
    vec4 cluster_grid;
    vec4 cluster_screen;
};

layout(std430, set = 2, binding = 1) buffer ClusterDepthRangesBuffer
{
    // WGSL atomics require scalar elements. This is the same pair of
    // adjacent uints per tile that reset and assignment access as uvec2.
    uint cluster_depth_ranges[];
};

void drp_record_cluster_depth()
{
    // Derive the tile from the same projection-space equation as clustered
    // shading. This avoids render-texture origin differences between backends.
    vec4 clip = cluster_projection * vec4(var_position.xyz, 1.0);
    vec2 ndc = clip.xy / max(abs(clip.w), 0.000001);
    vec2 pixel = (ndc * 0.5 + 0.5) * cluster_screen.xy;
    pixel = clamp(pixel, vec2(0.0), cluster_screen.xy - vec2(0.5));
    uvec2 dimensions = uvec2(cluster_grid.xy);
    uvec2 tile = min(uvec2(pixel / cluster_screen.z), dimensions - 1u);
    uint tile_index = tile.x + dimensions.x * tile.y;

    // Positive IEEE-754 floats retain numeric ordering when represented as
    // uints, allowing portable integer atomics in a fragment shader.
    uint depth = floatBitsToUint(max(-var_position.z, 0.000001));
    atomicMin(cluster_depth_ranges[tile_index * 2u], depth);
    atomicMax(cluster_depth_ranges[tile_index * 2u + 1u], depth);
}

#endif
