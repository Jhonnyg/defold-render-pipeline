#version 430
#include "/drp/features/gi/active.glsl"
#include "/builtins/materials/gltf_brdf.glsl"
#include "/drp/features/gi/graph.glsl"
layout(std430, set=2, binding=8) buffer TransferLight { vec4 light_data[]; };
layout(local_size_x=32) in;
#include "/drp/features/gi/lighting.glsl"
layout(std140,set=0,binding=0) uniform GiGather { vec4 gi_gains; vec4 gi_eye; };
#include "/drp/features/gi/gloss.glsl"
shared vec3 partial[32];
shared vec3 glossy[32], rough[32], middle[32];

#include "/drp/features/gi/link.glsl"

void main()
{
    if (gi_reuse != 0u) return;
    uint site = gl_WorkGroupID.x + gl_WorkGroupID.y * 32768u;
    // Transport-only rows also gather light for subsequent bounces.
    if (site >= graph[1]) return;
    uint lane = gl_LocalInvocationID.x;
    vec3 bounce = vec3(0.0), reflection = vec3(0.0);
    vec3 broad = vec3(0.0);
    vec3 mid = vec3(0.0);
    bool enabled = gi_eye.w > 0.0;
    vec3 center, n, v;
    float nv = 0.0;
    if (enabled) {
        center = light_data[gi_centers()+site].xyz;
        n = normalize(unpackSnorm4x8(graph[surface_record(site)+3u]).xyz);
        vec3 to_eye = gi_eye.xyz - center;
        v = to_eye * inversesqrt(max(dot(to_eye,to_eye),1e-10));
        nv = dot(n, v);
    }
    for (uint k = lane; k < 128u; k += 32u) {
        uint index = site * 128u + k;
        uint link = graph[graph[6] + index];
        uint high = bitfieldExtract(graph[graph[11] + index / 8u], int(index % 8u) * 4, 4);
        uint group = (link & 65535u) | (high << 16u);
        if (group >= graph[2]) continue;
        float weight = unpackHalf2x16(link).y;
        vec3 live = light_data[transfer_group_base() + group].rgb;
        bounce += weight * live;
        if (nv > 0.0 && weight > 0.0) {
            uint at = graph[5] + 2u*group;
            uint source = graph[at];
            // Only a singleton span has an unambiguous source position.
            if (graph[at+1u] != source+1u || source == site) continue;
            vec3 l;
            if (gi_eye.w > 1.5) {
                l = link_direction(index);
            } else {
                vec3 delta = light_data[gi_centers()+source].xyz - center;
                float ds = dot(delta,delta);
                if (ds < 1e-10) continue;
                l = delta*inversesqrt(ds);
            }
            vec3 outgoing = live + gi_mix(source, 2u, gi_gains.xyz);
            float nl = dot(n,l);
            if (nl <= 0.0) continue;
            vec3 h = normalize(v + l);
            float nh = clamp(dot(n,h),0.0,1.0);
            float f = pbr_evaluate_fresnel_schlick(vec3(0.04),vec3(1.0),dot(v,h)).x;
            vec3 flux = outgoing * (weight * PBR_PI * f);
            reflection += flux * kernel(nh,nl,nv,GI_SMOOTH);
            mid += flux * kernel(nh,nl,nv,GI_MID);
            broad += flux * kernel(nh,nl,nv,GI_ROUGH);
        }
    }
    partial[lane] = bounce;
    if (enabled) {
        glossy[lane] = reflection;
        middle[lane] = mid;
        rough[lane] = broad;
    }
    barrier();
    for (uint stride = 16u; stride > 0u; stride /= 2u) {
        if (lane < stride) {
            partial[lane] += partial[lane + stride];
            if (enabled) {
                glossy[lane] += glossy[lane + stride];
                middle[lane] += middle[lane + stride];
                rough[lane] += rough[lane + stride];
            }
        }
        barrier();
    }
    if (lane == 0u) {
        if (enabled) {
            uint axis = graph[surface_record(site)+2u]%6u/2u;
            vec3 tangent = v - n*nv;
            vec2 dir = vec2(tangent[(axis+1u)%3u],tangent[(axis+2u)%3u]);
            float packedDir = uintBitsToFloat(packSnorm2x16(dir));
            light_data[gi_glossy()+site] = vec4(gi_encode_rgb(glossy[0]),gi_encode_rgb(middle[0]),
                                                gi_encode_rgb(rough[0]),packedDir);
        }
        vec3 result = partial[0] + gi_mix(site, 1u, gi_gains.xyz);
        if (enabled && gi_eye.w < 1.5)
            light_data[gi_direct_base() + site].w = gi_pack_center(site,center);
        light_data[transfer_receiver_base() + site] = vec4(result, 1.0);
    }
}
