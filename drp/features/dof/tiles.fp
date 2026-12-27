#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D dof_coc;
uniform fs_tiles { vec4 dof_grid; };

vec4 tileBounds(ivec2 base, ivec2 size)
{
    vec2 bounds = vec2(0.0);
    // Negate the minima so one max() can merge all four channels.
    vec2 least = vec2(64.0);
    for (int y = 0; y < 4; ++y)
    for (int x = 0; x < 4; ++x)
    {
        vec2 r = texelFetch(dof_coc, min(base + ivec2(x, y), size - 1), 0).rg;
        bounds = max(bounds, r);
        least = min(least, r);
    }
    return vec4(bounds, -least);
}

void main()
{
    // One tile covers 16x16 scene pixels.
    ivec2 size = textureSize(dof_coc, 0);
    int span = int(dof_grid.y);
    ivec2 base = ivec2(var_texcoord0 * vec2((size + span - 1) / span)) * span;
    vec4 bounds = tileBounds(base, size);
    if (span == 8)
    {
        bounds = max(bounds, tileBounds(base + ivec2(4, 0), size));
        bounds = max(bounds, tileBounds(base + ivec2(0, 4), size));
        bounds = max(bounds, tileBounds(base + ivec2(4, 4), size));
    }
    out_fragColor = vec4(bounds.rg, -bounds.ba);
}
