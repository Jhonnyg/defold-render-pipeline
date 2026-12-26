#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D exposure_source;

#include "/drp/features/exposure/reduce.glsl"

void main()
{
    out_fragColor = vec4(drp_reduce_meter(var_texcoord0), 0.0, 1.0);
}
