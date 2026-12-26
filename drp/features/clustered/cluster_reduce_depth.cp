#version 430
#extension GL_EXT_samplerless_texture_functions : enable

// One workgroup owns a whole lighting tile, independent of the tile edge length.
// GTAO stores positive view depth in R32F. Its zero clear value denotes sky.
// On DX12 Defold inverts the offscreen viewport, so texel and cluster Y agree.
// Stay within the existing DRP profile minimum of 64 invocations and 4 rows.
layout(local_size_x = 16, local_size_y = 4, local_size_z = 1) in;

uniform highp sampler2D drp_scene_depth;
uniform ClusterReduceParams
{
    highp vec4 cluster_screen; // width, height, tile edge length, reciprocal edge
    highp vec4 cluster_grid;
};

layout(std430, set = 2, binding = 1) buffer ClusterDepthRangesBuffer
{
    uvec2 cluster_depth_ranges[];
};
layout(std430, set = 2, binding = 4) buffer ClusterCountersBuffer
{
    uint cluster_counters[4];
};

const uint lane_count = gl_WorkGroupSize.x * gl_WorkGroupSize.y;
shared uvec2 partial_ranges[lane_count];

void main()
{
    uvec2 tile = gl_WorkGroupID.xy;
    uvec2 start = tile * uint(cluster_screen.z);
    uvec2 stop = min(start + uint(cluster_screen.z), uvec2(cluster_screen.xy));
    uint lane = gl_LocalInvocationIndex;
    uvec2 range_bits = uvec2(0xffffffffu, 0u);

    for (uint y = start.y + gl_LocalInvocationID.y; y < stop.y; y += gl_WorkGroupSize.y)
    {
        for (uint x = start.x + gl_LocalInvocationID.x; x < stop.x; x += gl_WorkGroupSize.x)
        {
            float depth = texelFetch(drp_scene_depth, ivec2(x, y), 0).r;
            if (depth > 0.0)
            {
                uint bits = floatBitsToUint(depth);
                range_bits.x = min(range_bits.x, bits);
                range_bits.y = max(range_bits.y, bits);
            }
        }
    }

    // All lanes participate, including lanes outside the last partial tile.
    partial_ranges[lane] = range_bits;
    for (uint step_size = lane_count / 2u; step_size > 0u; step_size >>= 1u)
    {
        barrier();
        if (lane < step_size)
        {
            uvec2 other = partial_ranges[lane + step_size];
            range_bits.x = min(range_bits.x, other.x);
            range_bits.y = max(range_bits.y, other.y);
            partial_ranges[lane] = range_bits;
        }
    }

    if (lane == 0u)
    {
        uint index = tile.x + uint(cluster_grid.x) * tile.y;
        cluster_depth_ranges[index] = range_bits;
        // This dispatch replaces cluster_reset, including the allocation counters.
        if (index == 0u)
        {
            cluster_counters[0] = 0u;
            cluster_counters[1] = 0u;
            cluster_counters[2] = 0u;
            cluster_counters[3] = 0u;
        }
    }
}
