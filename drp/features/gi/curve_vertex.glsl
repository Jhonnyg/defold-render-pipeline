#ifndef GI_PROBE_RECEIVER
#include "/builtins/materials/gltf_brdf.glsl"
#include "/drp/features/gi/link.glsl"

vec3 gi_unpack_center(uint id)
{
    uint q = floatBitsToUint(light_data[gi_direct_base()+id].w);
    vec3 offset = vec3(uvec3(q,q>>10u,q>>20u)&1023u)/1023.0;
    float scale;
    vec3 cell = gi_cell(id,scale);
    return gi_origin() + (cell+offset)/scale;
}

const vec3 GI_Y = vec3(0.2126,0.7152,0.0722);

// First order variation of GGX D on the unit sphere, weighted by reflected
// luminance. Tangent gradients vanish at the vertex's own shading normal.
void gi_level(vec3 flux, vec3 tangent, float nh, float nl, float nv,
              float roughness, inout vec3 rgb, inout vec3 slope)
{
    vec3 light = flux * kernel(nh,nl,nv,roughness);
    float a = roughness*roughness;
    float b = 1.0-a*a;
    rgb += light;
    slope += tangent * (dot(light,GI_Y)*4.0*nh*b / (1.0-b*nh*nh));
}

// Only the vertices tagged by the curve bake revisit their existing links.
// Source lighting is already available from the diffuse pass.
void gi_curve_links(uint row, bool lobes)
{
    vec3 n = normalize(transpose(mat3(mtx_view))*var_normal);
    vec3 v = normalize(transpose(mat3(mtx_view))*(-var_position.xyz));
    float nv = max(dot(n,v),0.03);
    vec3 flux[8], moment[8];
    vec3 lo = vec3(0.0), mid = vec3(0.0), hi = vec3(0.0);
    vec3 dl = vec3(0.0), dm = vec3(0.0), dh = vec3(0.0);
    for (int i=0; i<8; ++i) {
        flux[i] = vec3(0.0);
        moment[i] = vec3(0.0);
    }
    for (uint j=0u; j<4u; ++j) {
        uint binding = graph[row+j];
        if (binding==0u) break;
        uint site = binding & 65535u;
        if (site>=gi_receiver_count()) continue;
        float w = float(binding>>16u)/65535.0;
        vec3 baseN = normalize(unpackSnorm4x8(graph[surface_record(site)+3u]).xyz);
        vec3 center = gi_vertex_gloss.x < 1.5 ? gi_unpack_center(site) : vec3(0.0);
        for (uint k=0u; k<128u; ++k) {
            uint index = site*128u+k;
            uint link = graph[graph[6]+index];
            float weight = unpackHalf2x16(link).y;
            if (weight<=0.0) continue;
            uint high = bitfieldExtract(graph[graph[11]+index/8u],int(index%8u)*4,4);
            uint group = (link&65535u) | (high<<16u);
            if (group>=graph[2]) continue;
            uint at = graph[5]+2u*group;
            uint source = graph[at];
            if (source==site || graph[at+1u]!=source+1u) continue;
            vec3 l;
            if (gi_vertex_gloss.x > 1.5) {
                l = link_direction(index);
            } else {
                vec3 delta = gi_unpack_center(source)-center;
                l = delta*inversesqrt(max(dot(delta,delta),1e-10));
            }
            float nl = dot(n,l);
            if (nl<=0.0) continue;
            // Adjust for the change in cosine sampling density. Bound the
            // ratio at grazing angles where the patch estimate is unreliable.
            float ratio = min(3.0,nl/max(dot(baseN,l),0.12));
            vec3 rgb = light_data[transfer_group_base()+group].rgb + gi_mix(source,2u,gi_vertex_gains.xyz);
            rgb *= w * weight * ratio;
            if (lobes) {
                int bin = (l.x<0.0 ? 1:0) + (l.y<0.0 ? 2:0) + (l.z<0.0 ? 4:0);
                flux[bin] += rgb;
                moment[bin] += l*dot(rgb,GI_Y);
            } else {
                vec3 h = normalize(l+v);
                float nh = clamp(dot(n,h),0.0,1.0);
                vec3 tangent = h-n*nh;
                float f = pbr_evaluate_fresnel_schlick(vec3(0.04),vec3(1.0),dot(v,h)).x;
                vec3 power = rgb * (PBR_PI*f);
                gi_level(power,tangent,nh,nl,nv,GI_SMOOTH,lo,dl);
                gi_level(power,tangent,nh,nl,nv,GI_MID,mid,dm);
                gi_level(power,tangent,nh,nl,nv,GI_ROUGH,hi,dh);
            }
        }
    }
    if (!lobes) {
        var_gloss = lo;
        var_mid = mid;
        var_broad = hi;
        gi_curve0 = vec4(dl,-dot(n,dl));
        gi_curve1 = vec4(dm,-dot(n,dm));
        gi_curve2 = vec4(dh,-dot(n,dh));
        return;
    }
    gi_curve0 = vec4(flux[0],moment[0].x);
    gi_curve1.xy = moment[0].yz;
    gi_curve1.zw = flux[1].xy;
    gi_curve2 = vec4(flux[1].z,moment[1]);
    gi_curve3 = vec4(flux[2],moment[2].x);
    gi_curve4.xy = moment[2].yz;
    gi_curve4.zw = flux[3].xy;
    gi_curve5 = vec4(flux[3].z,moment[3]);
    gi_curve6 = vec4(flux[4],moment[4].x);
    gi_curve7.xy = moment[4].yz;
    gi_curve7.zw = flux[5].xy;
    gi_curve8 = vec4(flux[5].z,moment[5]);
    gi_curve9 = vec4(flux[6],moment[6].x);
    gi_curve10.xy = moment[6].yz;
    gi_curve10.zw = flux[7].xy;
    gi_curve11 = vec4(flux[7].z,moment[7]);
}
#endif
