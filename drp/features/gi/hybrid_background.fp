#version 430
#extension GL_EXT_samplerless_texture_functions : enable
#include "/drp/features/gi/hybrid_packing.glsl"
in vec2 var_texcoord0;
out vec4 out_fragColor;
#include "/drp/features/gi/hybrid_depth.glsl"
uniform sampler2D gi_radiance;

void main()
{
    // Match the half-rate trace's sample centers, including odd viewports.
    ivec2 pixel = ivec2(var_texcoord0 * vec2(textureSize(gi_z,0)));
    float z = gi_view_depth(texelFetch(gi_z,pixel,0).r);
    vec3 light = gi_unpack_hdr(texelFetch(gi_radiance,pixel,0));
    out_fragColor = vec4(light,z);
}
