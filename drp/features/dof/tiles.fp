#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D dof_coc;

void main()
{
    // One tile covers 16x16 scene pixels.
    ivec2 size = textureSize(dof_coc, 0);
    ivec2 base = ivec2(var_texcoord0 * vec2((size + 7) / 8)) * 8;
    vec2 bounds = vec2(0.0);
    for (int y = 0; y < 8; ++y)
    for (int x = 0; x < 8; ++x)
        bounds = max(bounds, texelFetch(dof_coc, min(base + ivec2(x, y), size - 1), 0).rg);
    out_fragColor = vec4(bounds, 0.0, 1.0);
}
