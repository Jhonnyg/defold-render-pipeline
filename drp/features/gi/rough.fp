#version 430
#include "/drp/features/gi/hybrid.glsl"
#include "/drp/features/gi/trace.glsl"
#define GI_ATLAS_ONLY
#define GI_ROUGH_PASS
#include "/drp/features/gi/rough.glsl"

void main()
{
    out_fragColor = vec4(0.0);
    vec2 cell = floor(var_texcoord0*gi_rough_grid.xy);
    vec2 uv = (2.0*cell+0.5)*gi_screen.yz;
    vec4 normal = textureLod(gi_normal,uv,0.0);
    if (normal.a < 0.55) return;
    float z = gi_view_depth_at(uv);
    if (z <= 0.0) return;
    vec3 p = gi_view_point(uv,z);
    out_fragColor = gi_rough_lighting(p,normalize(normal.rgb*2.0-1.0),normal.a);
}
