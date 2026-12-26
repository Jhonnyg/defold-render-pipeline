#version 430
#include "/drp/features/gi/graph.glsl"
#define GI_ACTIVE_WRITE
#include "/drp/features/gi/active.glsl"
#include "/drp/features/gi/selection.glsl"
#include "/drp/features/gi/lighting.glsl"
layout(std430,set=2,binding=8) buffer TransferLight { vec4 light_data[]; };
layout(std140,set=0,binding=0) uniform GiSelective { vec4 gi_iteration; vec4 gi_gains; };
layout(local_size_x=32) in;
#include "/drp/features/gi/diffuse.glsl"

void main()
{
    uint site = gl_WorkGroupID.x + gl_WorkGroupID.y * 32768u;
    if (site >= graph[1]) return;
    // Both flags come from writable storage. WGSL requires every lane
    // to reach the reduction barriers even when the link reads can be skipped.
    bool reuse = gi_reuse != 0u;
    bool gather = !reuse && (selection[1] != 0u || selection[dirty_offset()+site] != 0u);
    vec3 result = gi_diffuse_gather(site, gather);
    if (reuse || gl_LocalInvocationID.x != 0u) return;

    // Reset the list before compact.cp appends actor candidates.
    if (site == 0u) gi_count = 0u;
    bool exact = gi_iteration.w == 0.0;
    uint at = history_offset(uint(gi_iteration.x), graph[2]+site, exact);
    uint target = transfer_receiver_base() + site;
    if (gather) {
        save_rgb(at, result, exact);
        selection[dirty_offset()+site] = 0u;
    } else {
        result = previous_rgb(at, exact);
    }
    light_data[target] = vec4(result, 1.0);
}
