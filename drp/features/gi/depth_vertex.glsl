#ifndef EDITOR
#include "/builtins/materials/lighting.glsl"
#include "/drp/features/gi/graph.glsl"
#define GI_DEPTH
#include "/drp/features/gi/sun.glsl"
#endif
void main()
{
    gltf_vertex_main();
#ifndef EDITOR
    // Identity view for this pass. Store normalized depth in the existing R32F pass.
    int sun = gi_sun();
    if (sun<0) {
        gl_Position = vec4(2.0,2.0,2.0,1.0);
        return;
    }
    vec3 q = gi_clip(var_position.xyz,sun);
    // Cancel the conservative culling scale, retaining backend clip adjustments.
    gl_Position = mtx_proj * vec4(q / mtx_proj[0][0], 1.0);
    var_position.z = -(q.z*0.5+0.5);
#endif
}
