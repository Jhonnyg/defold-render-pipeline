#version 430
#include "/drp/features/gi/hybrid.glsl"
#include "/drp/features/gi/trace.glsl"
#define GI_PROBE_RECEIVER
#define GI_ATLAS_ONLY
#define GI_ROUGH_PASS
#include "/drp/features/gi/rough.glsl"

void main()
{
    out_fragColor = vec4(0.0);
    vec2 cell = floor(var_texcoord0*gi_rough_grid.xy);
    bool extra = false;
    if (gi_rough_grid.z > 0.0) {
        // Put the 4x4 grid in one contiguous quadrant. Three more
        // quadrants interleave with it to complete the 2x2 grid.
        vec2 size = ceil(0.5*gi_rough_grid.xy);
        vec2 phase = step(size,cell);
        extra = any(greaterThan(phase,vec2(0.0)));
        if (extra && gi_rough_grid.w == 0.0) return;
        cell = 2.0*(cell-phase*size)+phase;
    }
    vec2 uv = (2.0*cell+0.5)*gi_screen.yz;
    vec4 normal = textureLod(gi_normal,uv,0.0);
    if (normal.a < 0.55 || (extra && normal.a >= gi_rough_grid.w)) return;
    float z = textureLod(gi_source,uv,0.0).a;
    if (z <= 0.0) return;
    vec3 p = gi_view_point(uv,z);
    out_fragColor = gi_rough_lighting(p,normalize(normal.rgb*2.0-1.0),normal.a);
}
