#version 430
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/active.glsl"
#include "/drp/features/gi/selection.glsl"
layout(local_size_x=32) in;

void main()
{
    if (gi_reuse != 0u) return;
    uint index = gl_WorkGroupID.x + gl_WorkGroupID.y * 32768u;
    uint lane = gl_LocalInvocationID.x;
    bool full = !incremental() || gi_count > scatter_limit();
    if (index == 0u && lane == 0u) selection[1] = full ? 1u : 0u;
    if (full || index >= gi_count) return;

    uint group = gi_ids[index];
    uint first = selection[range_offset(group)];
    uint end = selection[range_offset(group)+1u];
    for (uint j = first+lane; j < end; j += 32u) {
        uint word = selection[reverse_offset()+j/2u];
        uint site = (word >> (16u*(j%2u))) & 65535u;
        atomicOr(selection[dirty_offset()+site], 1u);
    }
}
