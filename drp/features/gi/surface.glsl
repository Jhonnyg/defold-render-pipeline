// Use the projected cell axes and neighbour ordering stored by Lightbaker.
flat in highp uint var_gi_anchor;
in highp float var_curve;
#ifndef GI_DIFFUSE_ONLY
#include "/drp/features/gi/gloss.glsl"
#endif
#ifndef GI_PROBE_RECEIVER
in highp vec3 var_gloss;
in highp vec3 var_broad;
in highp vec3 var_mid;
#include "/drp/features/gi/curve_pixel.glsl"
#endif

vec3 gi_weights(float f)
{
    return vec3(0.5*(1.0-f)*(1.0-f),0.5+f*(1.0-f),0.5*f*f);
}

#ifndef GI_DIFFUSE_ONLY
uniform GiReflections { vec4 gi_gloss; };
#endif
#include "/drp/features/gi/reflections.glsl"

bool gi_surface(vec3 p, vec3 normal, inout vec3 bounce, inout vec3 direct, inout uint anchor, inout vec3 reflection, inout vec3 broad, bool upper)
{
    if (anchor == 0u || var_gi.a < 0.999) return false;
    uint start = graph[28];
    uint mask = graph[29];
    uint offsets = start + 4u;
    uint ids = offsets + mask + 2u;
    uint label = graph[surface_record(anchor-1u) + 2u];
    vec3 origin = uintBitsToFloat(uvec3(graph[start],graph[start+1u],graph[start+2u]));
    vec3 grid = (p-origin)*uintBitsToFloat(graph[start+3u]);
    uint level = 0u;
    if (graph[8]!=0u) {
        uvec3 bounds = uvec3(graph[9],graph[13],graph[14]);
        vec3 fine = (p-origin)*uintBitsToFloat(graph[8]);
        if (all(greaterThanEqual(fine,vec3(bounds&65535u))) && all(lessThan(fine,vec3(bounds>>16u)))) {
            grid = fine;
            level = 8192u; // Cell tag only. Preserve fractional coordinates for the stencil.
        }
    }
    if (any(lessThan(grid,vec3(-0.001))) || any(greaterThanEqual(grid,vec3(16384.0)))) return false;
    uvec3 cell = uvec3(max(grid,vec3(0)));
    uint xy = level | cell.x | (cell.y<<14u);
    uint slot = offsets + (gi_hash(xy,cell.z ^ (label * 0x85ebca6bu)) & mask);
    for (uint j=graph[slot]; j<graph[slot+1u]; ++j) {
        uint center = graph[ids+j];
        if (center >= gi_receiver_count()) continue;
        uint r = surface_record(center);
        if (graph[r]!=xy || graph[r+1u]!=cell.z || graph[r+2u]!=label) continue;
        vec3 n = unpackSnorm4x8(graph[r+3u]).xyz;
        vec3 f = grid-vec3(cell);
        if (dot(normal,n)<0.90 || abs(dot(n,f)-uintBitsToFloat(graph[r+4u]))>0.2) return false;
        uint axis = label%6u/2u;
        vec3 wx = gi_weights(f[(axis+1u)%3u]);
        vec3 wy = gi_weights(f[(axis+2u)%3u]);
        uint base = gi_settings.w > 0.5 ? 0u : transfer_receiver_base();
        uint specBase = gi_settings.w > 0.5 ? gi_centers() : gi_glossy();
        vec3 sum = vec3(0.0), fixedSum=vec3(0.0);
        float weight = 0.0;
        for (uint k=0u;k<9u;++k) {
            uint index = k>4u ? k-1u : k;
            uint id = k==4u ? center : surface_neighbour(r,index);
            if (id >= gi_receiver_count()) continue;
            float w = wx[k%3u]*wy[k/3u];
            sum += w * light_data[base+id].rgb;
            fixedSum += w * light_data[gi_direct_base() + id].rgb;
#ifndef GI_PROBE_RECEIVER
            if (gi_gloss.x == 1.0) {
                vec4 entry = light_data[specBase+id];
                // Decode only the interval used by this pixel.
                reflection += w*gi_decode_rgb(upper ? entry.y : entry.x);
                broad += w*gi_decode_rgb(upper ? entry.z : entry.y);
            }
#endif
            weight += w;
        }
        anchor = center + 1u;
        reflection /= weight;
        broad /= weight;
        bounce = sum/weight;
        direct = fixedSum/weight;
        return true;
    }
    return false;
}
