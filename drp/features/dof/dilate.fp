#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D dof_tiles;
uniform fs_dilate { vec4 dof_lens; };

void main()
{
    ivec2 size = textureSize(dof_tiles, 0);
    ivec2 p = ivec2(var_texcoord0 * vec2(size));
    vec2 bounds = texelFetch(dof_tiles, p, 0).rg;
    // Include a guard tile so the gather can interpolate bounds across tile edges.
    int extent = 1 + int(ceil(max(-dof_lens.z, dof_lens.w) / 16.0));
    for (int y = -extent; y <= extent; ++y)
    for (int x = -extent; x <= extent; ++x)
    {
        ivec2 q = clamp(p + ivec2(x, y), ivec2(0), size - 1);
        vec2 radii = texelFetch(dof_tiles, q, 0).rg;
        vec2 separation = max(vec2(abs(x), abs(y)) - 2.0, vec2(0.0)) * 16.0;
        float distancePx = length(separation);
        bounds = max(bounds, radii * smoothstep(distancePx - 2.0, distancePx, radii));
    }
    out_fragColor = vec4(bounds, 0.0, 1.0);
}
