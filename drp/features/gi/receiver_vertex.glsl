out highp vec4 var_gi;
#ifdef GI_ADAPTIVE
out highp vec4 var_fixed;
#else
out highp vec3 var_fixed;
#endif
out highp vec3 var_world;
#ifndef EDITOR
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/curve_inputs.glsl"
#ifdef GI_VOLUME_MODEL
layout(std140, set=0, binding=4) uniform GiVolumeReceiver { vec4 gi_volume_options; vec4 volume_sky; };
float volume_receive(vec3 p,vec3 n,vec4 options,vec3 skyColor,out vec3 indirect,out vec3 fixedLight,out vec3 fixtures);
#ifdef GI_VOLUME_FIXTURES
vec3 volume_fixtures(vec3 p,vec3 n,vec3 lamps,vec4 gains);
#endif
#endif

void gi_apply_hint(uint hint)
{
    var_curve = hint == 127u ? 1.0 : 0.0;
#ifdef GI_ADAPTIVE
    // Edge lengths use units of 1/32 patch cells.
    if (hint >= 128u && hint < 255u && float(255u - hint) <= gi_lookup.z * 32.0)
        var_fixed.w = 1.0;
#endif
}

// DBR1 stores an exact 16-bit row and 8-bit reconstruction hint in U.
// V is a signed signature. Bob may flip V when importing the generated glTF.
// Never dereference a mesh-provided row until both range and signature match.
uint gi_bound_row(uint xy, uint z, vec3 n)
{
    float signature = abs(texcoord1.y - 0.5) - 0.5;
    float code = texcoord1.x * 256.0;
    if (!(signature >= 4194304.0 && signature < 8388608.0 &&
          code >= 0.0 && texcoord1.x < gi_lookup.y && code == floor(code))) return 0u;
    uint normal = packSnorm4x8(vec4(n, 0.0)) & 0x00ffffffu;
    uint seed = uint(-gi_lookup.x - 1.0);
    uint key = gi_hash(xy ^ normal, z ^ uint(code) ^ seed) & 0x003fffffu;
    if (signature != float(0x00400000u + key)) return 0u;

    gi_apply_hint(uint(code) & 255u);
    return graph[10] + 4u * uint(texcoord1.x);
}

// A missed signature (including a changed transform) uses the original
// position and normal lookup, just like an ordinary mesh without bindings.
uint gi_find_row(vec3 p, vec3 n, out bool bound)
{
    bound = false;
    vec3 origin = uintBitsToFloat(uvec3(graph[20],graph[21],graph[22]));
    vec3 cell = floor((p-origin)*uintBitsToFloat(graph[19]));
    if (!all(greaterThanEqual(cell,vec3(0.0))) || !all(lessThan(cell,vec3(65536.0))))
        return 0u;
    uvec3 xyz = uvec3(cell);
    uint xy = xyz.x | (xyz.y<<16u);
    if (gi_lookup.x < 0.0) {
        uint binding = gi_bound_row(xy, xyz.z, n);
        if (binding != 0u) {
            bound = true;
            return binding;
        }
    }
    uint bucket = graph[16] + (gi_hash(xy,xyz.z) & graph[18]);
    uint row = 0u;
    float best = 0.65;
    uint hint = 0u;
    for (uint j=graph[bucket];j<graph[bucket+1u];++j) {
        uint i = graph[17] + j*3u;
        if (graph[i]!=xy || (graph[i+1u]&65535u)!=xyz.z) continue;
        uint packedNormal = graph[i+2u];
        vec3 normal = unpackSnorm4x8(packedNormal).xyz;
        float score = dot(n,normal);
        if (score>best) {
            best = score;
            hint = packedNormal >> 24u;
            uint index = graph[i+1u] >> 16u;
            row = index < uint(gi_lookup.y) ? graph[10] + 4u*index : 0u;
        }
    }
    if (row != 0u) gi_apply_hint(hint);
    return row;
}

uint gi_prebound_row()
{
    // Bob may flip V. The signed tag distinguishes this bake from ordinary UVs.
    if (abs(texcoord1.y-0.5) != gi_lookup.x+0.5 ||
        !(texcoord1.x >= 1.0 && texcoord1.x <= gi_lookup.y)) return 0u;
    return graph[10] + 4u*(uint(texcoord1.x)-1u);
}

vec4 gi_receiver(uint row)
{
    if (row==0u) return vec4(0.0);
    uint anchor = graph[row] & 65535u;
    if (anchor >= gi_receiver_count()) return vec4(0.0);
    var_gi_anchor = anchor + 1u;
    vec4 light = vec4(0.0);
    for (uint i=0u;i<4u;++i) {
        uint tap = graph[row+i];
        if (tap==0u) break;
        uint id = tap & 65535u;
        if (id >= gi_receiver_count()) continue;
        float w=float(tap>>16u)/65535.0;
        light += w * light_data[transfer_receiver_base()+id];
#ifndef GI_PROBE_RECEIVER
        if (gi_vertex_gloss.x > 0.0) {
            vec4 entry = light_data[gi_glossy()+id];
            var_gloss += w*gi_decode_rgb(entry.x);
            var_mid += w*gi_decode_rgb(entry.y);
            var_broad += w*gi_decode_rgb(entry.z);
        }
#endif
        var_fixed.rgb += w * light_data[gi_direct_base()+id].rgb;
    }
    return light;
}
#include "/drp/features/gi/curve_vertex.glsl"
#endif
void main()
{
    gltf_vertex_main();
    var_gi = vec4(0.0);
    var_fixed.rgb = vec3(0.0);
#ifdef GI_ADAPTIVE
    var_fixed.w = 0.0;
#endif
    var_world = vec3(0.0);
#ifndef EDITOR
#ifndef GI_PROBE_RECEIVER
    var_gloss = vec3(0.0);
    var_broad = vec3(0.0);
    var_mid = vec3(0.0);
    gi_curve0 = vec4(0.0);
    gi_curve1 = vec4(0.0);
    gi_curve2 = vec4(0.0);
    gi_curve3 = vec4(0.0);
    gi_curve4 = vec4(0.0);
    gi_curve5 = vec4(0.0);
    gi_curve6 = vec4(0.0);
    gi_curve7 = vec4(0.0);
    gi_curve8 = vec4(0.0);
    gi_curve9 = vec4(0.0);
    gi_curve10 = vec4(0.0);
    gi_curve11 = vec4(0.0);
#endif
    var_curve = 0.0;
#ifdef PBR_SKINNED
    var_gi_anchor = GI_SKIN_HINT << 24u;
    var_world = transpose(mat3(mtx_view)) * (var_position.xyz - mtx_view[3].xyz);
#else
    var_gi_anchor = 0u;
    var_world = (gi_world * vec4(position.xyz,1.0)).xyz;
    bool bound = gi_lookup.x > 0.0;
    uint row;
    if (bound) row = gi_prebound_row();
    else row = gi_find_row(var_world, transpose(mat3(mtx_view))*var_normal, bound);
    var_gi = gi_receiver(row);
    if (bound && var_gi_anchor != 0u) var_gi_anchor |= GI_PREBOUND;
#ifndef GI_PROBE_RECEIVER
    if (var_curve > 0.5 && gi_vertex_gloss.x > 0.0 && gi_vertex_gloss.z > 0.5)
        gi_curve_links(row, gi_vertex_gloss.z > 1.5);
#endif
#ifdef GI_ADAPTIVE
    if (var_gi.a < 0.999) var_fixed.w = 0.0;
#endif
    // A centered rigid model owns its proxy even when two spheres touch.
    if (row == 0u) {
        for (uint i = 0u; i < uint(gi_lookup.w); ++i) {
            uint base = gi_actor_base(i);
            vec4 obj = light_data[base];
            vec3 delta = gi_world[3].xyz - obj.xyz;
            if (dot(delta,delta) < 1e-6*obj.w*obj.w && light_data[base+1u].z > 0.0) {
                var_gi_anchor = (i+1u) << 24u;
                break;
            }
        }
#ifdef GI_VOLUME_MODEL
        if (var_gi_anchor == 0u && gi_volume_options.x > 1.5) {
            vec3 p = gi_world[3].xyz;
            vec3 n = normalize(transpose(mat3(mtx_view))*var_normal);
            vec3 rgb, fixedLight, mask;
            float w = volume_receive(p,n,gi_volume_options,volume_sky.rgb,rgb,fixedLight,mask);
#ifdef GI_VOLUME_FIXTURES
            fixedLight += volume_fixtures(p,n,mask,gi_volume_options);
#endif
            if (w > 0.0) {
                var_gi = vec4(mix(var_gi.rgb,rgb,w),1);
                var_fixed.rgb = mix(var_fixed.rgb,fixedLight,w);
            }
        }
#endif
    }
#endif
#endif
}
