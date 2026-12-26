#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D dof_half;
uniform sampler2D dof_quarter;
uniform sampler2D dof_eighth;
uniform sampler2D dof_coc;
uniform sampler2D dof_tiles;
// Field sign, rings, tap count, highest available pyramid level.
uniform fs_gather { vec4 dof_field; };

// Match the reconstruction footprint to the spacing between samples.
// Crossfade adjacent levels instead of popping between mip levels on a rack focus.
vec4 sampleField(vec2 pixel, float level)
{
    vec2 uv1 = pixel / vec2(textureSize(dof_half, 0));
    vec2 uv2 = pixel / (2.0 * vec2(textureSize(dof_quarter, 0)));
    vec2 uv3 = pixel / (4.0 * vec2(textureSize(dof_eighth, 0)));
    if (level <= 0.0) return textureLod(dof_half, uv1, 0.0);
    vec4 mid = textureLod(dof_quarter, uv2, 0.0);
    if (level < 1.0) return mix(textureLod(dof_half, uv1, 0.0), mid, level);
    return mix(mid, textureLod(dof_eighth, uv3, 0.0), level - 1.0);
}

void main()
{
    bool front = dof_field.x < 0.0;
    ivec2 size = textureSize(dof_coc, 0);
    ivec2 p = ivec2(var_texcoord0 * vec2(size));
    vec2 center = vec2(p) + 0.5;
    vec2 bounds = textureLod(dof_tiles, center / (8.0 * vec2(textureSize(dof_tiles, 0))), 0.0).rg;
    vec2 local = texelFetch(dof_coc, p, 0).rg;
    // Near samples must reach beyond their own silhouette. Far blur only
    // needs to fill the center pixel and the exposed edge under a near disc.
    bool fill = !front && local.x > 0.5 && local.y <= 0.5;
    float radius = front ? bounds.x : (fill ? local.x : min(bounds.y, local.y * 2.0));
    if (radius <= 0.5)
    {
        out_fragColor = vec4(0.0);
        return;
    }

    // The minimum must come from this exact tile. Interpolating it
    // could hide a depth edge and incorrectly admit a sharp highlight.
    vec2 least = texelFetch(dof_tiles, p / 8, 0).ba;
    bool uniformDisc = fill || (front ? least.x : least.y) >= radius;
    float spacing = radius / (dof_field.y + 0.5);
    float level = clamp(log2(spacing * 0.55), 0.0, dof_field.w);
    vec4 sum = vec4(0.0);
    // At 1080p with the default limit this is 91 taps. Stagger rings to avoid
    // spokes. Rotate the offset incrementally rather than evaluating per tap.
    for (int ring = 0; ring <= int(dof_field.y); ++ring)
    {
        int taps = max(1, ring * 6);
        float angle = 6.2831853 / float(taps);
        mat2 stepRotation = mat2(cos(angle), sin(angle), -sin(angle), cos(angle));
        float distancePx = float(ring) * spacing;
        float start = float(ring) * 2.39996323;
        vec2 offset = vec2(cos(start), sin(start)) * (0.5 * distancePx);
        if (uniformDisc)
        {
            // The whole footprint contributes with the same radius. No
            // source CoC lookup is needed, and the weight is constant per ring.
            float reach = clamp((radius - distancePx) / max(1.0, spacing) + 0.5, 0.0, 1.0);
            float scale = min(1.0, radius);
            float weight = reach * scale * scale;
            for (int tap = 0; tap < taps; ++tap)
            {
                sum += sampleField(center + offset, level) * weight;
                offset = stepRotation * offset;
            }
            continue;
        }
        for (int tap = 0; tap < taps; ++tap)
        {
            vec2 pixel = center + offset;
            offset = stepRotation * offset;
            // Only admit sources whose own disc covers this point. Using
            // only the destination's radius duplicates lights at depth steps.
            vec4 source = textureLod(dof_coc, pixel / vec2(size), 0.0);
            float support = front ? source.b : source.a;
            float r = min(radius, (front ? source.r : source.g) / max(0.25, support));
            float reach = clamp((r - distancePx) / max(1.0, spacing) + 0.5, 0.0, 1.0);
            if (reach <= 0.0) continue;
            float scale = radius / max(max(r, spacing), 1.0);
            // Resist leaking coarse highlight color onto a much sharper
            // neighbor at a depth step, especially on thin foreground edges.
            vec4 value = sampleField(pixel, level * smoothstep(0.0, radius * 0.6, r));
            float weight = reach * scale * scale;
            if (!front) weight *= support;
            sum += value * weight;
        }
    }
    // Premultiplied coverage avoids amplifying sparse highlights along a
    // silhouette. Resolve it only after the full-resolution interpolation.
    out_fragColor = sum / max(dof_field.z, sum.a);
}
