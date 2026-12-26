#version 430
#include "/drp/features/gi/graph.glsl"
#define GI_ACTIVE_WRITE
#include "/drp/features/gi/active.glsl"
#include "/drp/features/gi/selection.glsl"
layout(std430,set=2,binding=8) buffer TransferLight { vec4 light_data[]; };
layout(std140,set=0,binding=0) uniform GiChange { vec4 gi_iteration; };
layout(local_size_x=64) in;

// groups.cp resets the compaction list before each bounce. Its capacity
// is the number of rows, which can be smaller than the number of groups.
void main()
{
    uint id = gl_GlobalInvocationID.x;
    if (gi_reuse != 0u || id >= graph[2]) return;
    uint source = transfer_group_base() + id;
    bool exact = gi_iteration.w == 0.0;
    uint at = history_offset(uint(gi_iteration.x), id, exact);
    vec3 current = light_data[source].rgb;
    if (incremental()) {
        vec3 previous = previous_rgb(at, exact);
        vec3 delta = abs(current - previous);
        if (max(delta.r, max(delta.g, delta.b)) <= gi_iteration.w) {
            // Use the last accepted value even when another changed group
            // triggers a gather. Slow changes accumulate to the cutoff.
            light_data[source].rgb = previous;
            return;
        }
        uint index = atomicAdd(gi_count, 1u);
        if (index < scatter_limit()) gi_ids[index] = id;
    }
    save_rgb(at, current, exact);
}
