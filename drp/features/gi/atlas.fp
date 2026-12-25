#version 430
in vec2 var_texcoord0;
out vec4 out_fragColor;
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/lighting.glsl"
#include "/drp/features/gi/probe_layout.glsl"
#include "/drp/features/gi/gloss.glsl"
uniform GiAtlas { vec4 gi_atlas_params; };
layout(std430, set=2, binding=8) readonly buffer TransferLight { vec4 light_data[]; };

void main()
{
    uint base = gi_probe_base();
    uint count = graph[base+1u];
    uint tail = gi_probe_tail(base,count);
    uint flags = graph[tail];
    bool glow = (flags & 1u) != 0u;
    uvec2 pixel = min(uvec2(var_texcoord0*gi_atlas_params.xy),uvec2(gi_atlas_params.xy)-1u);
    uint baseHeight = uint(gi_atlas_params.z);
    if (pixel.y >= baseHeight) {
        uint side = gi_polished_side(flags);
        uint tile = side + 2u;
        pixel.y -= baseHeight;
        if (pixel.x >= 3u*tile) {
            out_fragColor = vec4(0.0);
            return;
        }
        uint face = 3u*(pixel.y/tile) + pixel.x/tile;
        uint id = (face*tile + pixel.y%tile)*tile + pixel.x%tile;
        vec3 rgb = light_data[gi_polished_light(count,glow)+id].rgb;
        if (glow && gi_atlas_params.w > 0.0) {
            uint texels = gi_polished_before(flags,count)*gi_polished_level(side);
            uint first = gi_polished_base(tail+1u,count,true);
            uint colors = gi_polished_sky(first,texels,flags) + texels/4u;
            rgb += gi_atlas_params.w*gi_decode_rgb(uintBitsToFloat(graph[colors+id]));
        }
        out_fragColor = vec4(rgb,0.0);
        return;
    }
    if (pixel.x >= 108u) {
        out_fragColor = vec4(0.0);
        return;
    }
    uint layer = pixel.y/18u;
    uint face = pixel.x/18u;
    uint texel = face*324u + (pixel.y%18u)*18u + pixel.x%18u;
    uint start = gi_faces_base();
    if (layer < 3u*count) {
        out_fragColor = light_data[start+layer*GI_PROBE_LEVEL+texel];
    } else if (layer < 6u*count) {
        out_fragColor = vec4(light_data[start+layer*GI_PROBE_LEVEL+texel].rgb,0.0);
    } else {
        uint probe = layer-6u*count;
        out_fragColor = gi_unpack_source(light_data[start+(count+probe)*GI_PROBE_TEXELS+texel].w);
    }
}
