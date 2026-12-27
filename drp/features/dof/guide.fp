#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D dof_depth;
uniform sampler2D dof_coc;
uniform fs_guide { vec4 dof_viewport; };

void main()
{
    // Match the exact 2x2 gather footprint, including partial edges.
    ivec2 p = ivec2(var_texcoord0 * vec2(textureSize(dof_coc, 0)));
    ivec2 last = textureSize(dof_depth, 0) - 1;
    vec2 range = vec2(1.0, 0.0);
    for (int y = 0; y < 2; ++y)
    for (int x = 0; x < 2; ++x)
    {
        float depth = texelFetch(dof_depth, min(p * 2 + ivec2(x, y), last), 0).r;
        range = vec2(min(range.x, depth), max(range.y, depth));
    }
    // Linear depths and radii at the two ends of the footprint. A mixed
    // silhouette can have two entirely different reprojection depths.
    vec2 linearDepth = -dof_viewport.w / max(vec2(1e-8), -dof_viewport.z - (2.0 * range - 1.0));
    out_fragColor = vec4(min(linearDepth, vec2(65000.0)), texelFetch(dof_coc, p, 0).rg);
}
