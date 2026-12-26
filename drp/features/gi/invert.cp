#version 430
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/active.glsl"
#include "/drp/features/gi/selection.glsl"

layout(local_size_x=128) in;
layout(std140,set=0,binding=0) uniform GiInvert { vec4 gi_build; };

void main()
{
    uint id = gl_GlobalInvocationID.x;
    uint phase = uint(gi_build.x);
    if (phase == 0u) {
        // Clear allocation cursor, group ranges and the packed ID words.
        if (id < dirty_offset()) selection[id] = 0u;
        if (id < uint(gi_build.y)) selection[reverse_offset()+id] = 0u;
        return;
    }
    if (phase == 2u) {
        if (id >= graph[2]) return;
        uint at = range_offset(id);
        uint size = selection[at+1u];
        // Adjacent groups may share a word. Phase 3 uses atomic OR for each half.
        uint first = atomicAdd(selection[0], size);
        selection[at] = first;
        selection[at+1u] = first;
        return;
    }

    // One lane per link. The graph has at most 65535 rows.
    uint link = graph[graph[6]+id];
    if ((link >> 16u) == 0u) return;
    uint high = bitfieldExtract(graph[graph[11]+id/8u], int(id%8u)*4, 4);
    uint group = (link & 65535u) | (high << 16u);
    if (group >= graph[2]) return;
    uint index = atomicAdd(selection[range_offset(group)+1u], 1u);
    if (phase == 3u)
        atomicOr(selection[reverse_offset()+index/2u], (id/128u) << (16u*(index%2u)));
}
