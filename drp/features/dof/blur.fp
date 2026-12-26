#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D dof_source;
uniform sampler2D dof_coc;
uniform sampler2D dof_tiles;
// Field sign, maximum pairs per side, axis (horizontal or vertical).
uniform fs_blur { vec4 dof_field; vec4 dof_grid; };

void main()
{
    ivec2 size = textureSize(dof_source, 0);
    ivec2 p = ivec2(var_texcoord0 * vec2(size));
    vec2 center = vec2(p) + 0.5;
    bool front = dof_field.x < 0.0;

    // Near color must spread beyond its silhouette in both passes. Far
    // color fills the hole under that silhouette, even with far blur off.
    vec2 tileUV = center / (dof_grid.y * vec2(textureSize(dof_tiles, 0)));
    vec2 bounds = textureLod(dof_tiles, tileUV, 0.0).rg;
    float radius = bounds.x;
    if (!front)
    {
        // Vary the width smoothly across depth steps. An abrupt change
        // inside a highlight can split it into several bright stripes.
        float stepSize = max(bounds.x, bounds.y) / (3.0 * dof_grid.x);
        radius = 0.0;
        for (int y = -1; y <= 1; ++y)
        for (int x = -1; x <= 1; ++x)
        {
            vec2 uv = (center + vec2(x, y) * stepSize) / vec2(size);
            vec2 radii = textureLod(dof_coc, uv, 0.0).rg;
            radius += max(radii.x, radii.y);
        }
        radius /= 9.0;
    }
    // Subtract the Gaussian's value at the cutoff from every tap.
    const float edge = 0.0625; // exp2(-4)
    float total = 1.0 - edge;
    vec4 sum = texelFetch(dof_source, p, 0) * total;
    // A truncated Gaussian softens the corners of the separable kernel.
    // Combine adjacent weights into a single linear fetch per side. The
    // support grows continuously, without moving the underlying tap grid.
    float extent = radius / dof_grid.x + 0.5;
    for (int i = 0; i < int(dof_field.y); ++i)
    {
        vec2 distances = vec2(1.0, 2.0) + 2.0 * float(i);
        if (distances.x >= extent) break;
        vec2 weights = max(vec2(0.0), exp2(-4.0 * distances * distances / (extent * extent)) - edge);
        float w = weights.x + weights.y;
        if (w == 0.0) break;
        vec2 offset = dof_field.zw * (distances.x + weights.y / w);
        sum += w * (textureLod(dof_source, (center - offset) / vec2(size), 0.0)
                  + textureLod(dof_source, (center + offset) / vec2(size), 0.0));
        total += 2.0 * w;
    }
    out_fragColor = sum / total;
}
