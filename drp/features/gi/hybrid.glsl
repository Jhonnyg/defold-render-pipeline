// Bob splits textures and samplers for WGSL. Keep integer texel loads exact.
#extension GL_EXT_samplerless_texture_functions : enable
in vec2 var_texcoord0;
out vec4 out_fragColor;
#include "/drp/features/gi/hybrid_packing.glsl"
uniform sampler2D gi_normal;
#define GI_CAPTURE_DEPTH
#include "/drp/features/gi/hybrid_depth.glsl"

vec3 gi_view_point(vec2 uv, float z)
{
    vec2 focal = vec2(drp_ao_projection[0][0],drp_ao_projection[1][1]);
    return vec3((2.0*uv-1.0+drp_ao_projection[2].xy)/focal,-1.0)*z;
}

float gi_polish(float r)
{
    return 1.0-smoothstep(0.24,0.50,r);
}
