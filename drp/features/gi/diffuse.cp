#version 430
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/active.glsl"
#include "/drp/features/gi/lighting.glsl"
layout(std430,set=2,binding=8) buffer TransferLight { vec4 light_data[]; };
layout(std140,set=0,binding=0) uniform GiDiffuse { vec4 gi_gains; };
layout(local_size_x=32) in;
#include "/drp/features/gi/diffuse.glsl"

void main()
{
    if (gi_reuse != 0u) return;
    uint site = gl_WorkGroupID.x + gl_WorkGroupID.y * 32768u;
    if (site >= graph[1]) return;
    vec3 result = gi_diffuse_gather(site, true);
    if (gl_LocalInvocationID.x == 0u)
        light_data[transfer_receiver_base()+site] = vec4(result, 1.0);
}
