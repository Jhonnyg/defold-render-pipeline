#version 430
#include "/drp/features/gi/graph.glsl"
layout(std430, set=2, binding=8) buffer TransferLight { vec4 light_data[]; };
layout(local_size_x=32) in;
#include "/drp/features/gi/lighting.glsl"
layout(std140,set=0,binding=0) uniform GiGather { vec4 gi_gains; vec4 gi_volume_options; };
shared vec3 partial[32];

void main()
{
    uint site = gl_WorkGroupID.x + gl_WorkGroupID.y * 32768u;
    if (site >= graph[4]) return;
    uint lane = gl_LocalInvocationID.x;
    vec3 bounce = vec3(0.0);
    for (uint k = lane; k < 128u; k += 32u) {
        uint index = site * 128u + k;
        uint link = graph[graph[6] + index];
        uint high = bitfieldExtract(graph[graph[11] + index / 8u], int(index % 8u) * 4, 4);
        uint group = (link & 65535u) | (high << 16u);
        if (group < graph[2])
            bounce += unpackHalf2x16(link).y * light_data[transfer_group_base() + group].rgb;
    }
    partial[lane] = bounce;
    barrier();
    for (uint stride = 16u; stride > 0u; stride /= 2u) {
        if (lane < stride) partial[lane] += partial[lane + stride];
        barrier();
    }
    if (lane == 0u) {
        vec3 result = partial[0] + gi_mix(site, 1u, gi_gains.xyz);
        vec3 fixedLight = gi_mix(site, 0u, gi_gains.xyz);
        // Only a directional source pass initializes this slot before gather.
        if (gi_volume_options.y > 0.5) fixedLight += light_data[gi_direct_base() + site].rgb;
        light_data[gi_direct_base() + site] = vec4(fixedLight, 1.0);
        light_data[transfer_receiver_base() + site] = vec4(result, 1.0);
    }
}
