#version 430
#include "/drp/features/gi/graph.glsl"
#define GI_ACTIVE_WRITE
#include "/drp/features/gi/active.glsl"
layout(std430, set=2, binding=8) buffer TransferLight { vec4 light_data[]; };
layout(std140,set=0,binding=0) uniform GiGroups { vec4 gi_iteration; };
layout(local_size_x=64) in;

void main()
{
    if (gi_reuse != 0u) return;
    uint id = gl_GlobalInvocationID.x;
    // Every graph has at least one group. Reset here so the write completes
    // before any workgroup in the later proxy compaction dispatch can append.
    if (id == 0u) gi_count = 0u;
    if (id >= graph[2]) return;
    uint address = graph[5] + id * 2u;
    uint start = graph[address], end = graph[address + 1u];
    uint base = gi_iteration.x > 0.0 ? transfer_receiver_base() : 0u;
    vec4 total = vec4(0.0);
    // Only add values inside the half-open interval. Long groups can
    // consume complete 128-source blocks in one read each.
    while (start < end) {
        if (start % 128u == 0u && end - start >= 128u) {
            total += light_data[graph[1] + start / 128u];
            start += 128u;
        } else {
            total += light_data[base + start];
            ++start;
        }
    }
    // Group areas are static.
    float area = uintBitsToFloat(graph[graph[12]+id]);
    light_data[transfer_group_base() + id] = area > 0.0 ? total / area : vec4(0.0);
}
