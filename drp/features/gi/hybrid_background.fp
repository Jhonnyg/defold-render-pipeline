#version 430
#include "/drp/features/gi/hybrid_packing.glsl"
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D gi_source;
uniform sampler2D gi_radiance;

void main()
{
    // Match the half-rate trace's sample centers, including odd viewports.
    ivec2 pixel = ivec2(var_texcoord0 * vec2(textureSize(gi_source,0)));
    float z = texelFetch(gi_source,pixel,0).a;
    vec3 light = gi_unpack_hdr(texelFetch(gi_radiance,pixel,0));
    out_fragColor = vec4(light,z);
}
