#ifndef EDITOR
#include "/builtins/materials/lighting.glsl"
#define GI_DEPTH
#include "/drp/features/gi/spot.glsl"
#endif
void main() {
    gltf_vertex_main();
#ifndef EDITOR
    int i=gi_spot();
    if(i<0){gl_Position=vec4(2,2,2,1);return;}
    vec4 beam=gi_beam(var_position.xyz,i);
    // Use the same culling projection as the directional shadow pass.
    gl_Position = mtx_proj * vec4(beam.xyz / mtx_proj[0][0], beam.w);
    var_position.z=-beam.w/max(lights[i].direction_range.w,.01);
#endif
}
