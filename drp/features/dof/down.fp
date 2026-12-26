#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D dof_source;

void main()
{
    // One bilinear fetch integrates all four texels of a 2x2 footprint.
    ivec2 size = textureSize(dof_source, 0);
    vec2 p = floor(var_texcoord0 * vec2((size + 1) / 2)) * 2.0 + 1.0;
    out_fragColor = textureLod(dof_source, p / vec2(size), 0.0);
}
