#version 430
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/active.glsl"
#include "/drp/features/gi/selection.glsl"
#include "/drp/features/gi/lighting.glsl"
layout(std430,set=2,binding=8) buffer TransferLight { vec4 light_data[]; };
layout(std140,set=0,binding=0) uniform GiSelective { vec4 gi_iteration; vec4 gi_gains; };
layout(local_size_x=32) in;
#include "/drp/features/gi/diffuse.glsl"

void main()
{
    if (gi_reuse != 0u) return;
    uint site = gl_WorkGroupID.x + gl_WorkGroupID.y * 32768u;
    if (site >= graph[1]) return;
    uint lane = gl_LocalInvocationID.x;
    bool exact = gi_iteration.w == 0.0;
    uint at = history_offset(uint(gi_iteration.x), graph[2]+site, exact);
    uint target = transfer_receiver_base() + site;
    // Return the list to compact.cp before it appends actor candidates.
    if (site == 0u && lane == 0u) gi_count = 0u;
    if (selection[1] == 0u && selection[dirty_offset()+site] == 0u) {
        if (lane == 0u) light_data[target] = vec4(previous_rgb(at, exact), 1.0);
        return;
    }

    vec3 result = gi_diffuse_gather(site);
    if (lane == 0u) {
        save_rgb(at, result, exact);
        light_data[target] = vec4(result, 1.0);
        selection[dirty_offset()+site] = 0u;
    }
}
