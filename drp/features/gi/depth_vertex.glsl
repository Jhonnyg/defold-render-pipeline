#ifndef EDITOR
#include "/builtins/materials/lighting.glsl"
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/sun.glsl"
#include "/drp/features/gi/spot.glsl"
uniform GiShadowMode { vec4 gi_shadow_mode; };
#endif
void main()
{
    gltf_vertex_main();
#ifndef EDITOR
    // Identity view for this pass. Store normalized depth in the existing R32F pass.
    bool spot = gi_shadow_mode.x > 0.5;
    int index = spot ? gi_spot() : gi_sun();
    if (index < 0) {
        gl_Position = vec4(2.0,2.0,2.0,1.0);
        return;
    }
    // Cancel the conservative culling scale, retaining backend clip adjustments.
    if (spot) {
        vec4 beam = gi_beam(var_position.xyz, index);
        gl_Position = mtx_proj * vec4(beam.xyz / mtx_proj[0][0], beam.w);
        var_position.z = -beam.w / max(lights[index].direction_range.w, 0.01);
    } else {
        vec3 q = gi_clip(var_position.xyz, index);
        gl_Position = mtx_proj * vec4(q / mtx_proj[0][0], 1.0);
        var_position.z = -(q.z * 0.5 + 0.5);
    }
#endif
}
