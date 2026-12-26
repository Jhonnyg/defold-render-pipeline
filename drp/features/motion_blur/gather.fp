#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D blur_color;
uniform sampler2D blur_neighbor;
#include "/drp/features/motion_blur/velocity.glsl"

// Integrate the center surface first. A crossing path only contributes
// where a closer sample actually travels through this pixel.
vec3 integrate(vec2 uv, vec4 center, float opacity, vec3 base, vec2 path, bool crossing, int budget)
{
    float radius = length(path);
    vec2 axis = path / radius;
    int pairs = min(budget, int(ceil(radius)));
    float spacing = radius / (float(pairs) + 0.5);
    float width = max(spacing, 1.0);
    vec2 stepUV = axis * spacing / blur_viewport.xy;
    vec2 margin = 0.5 / blur_viewport.xy;
    vec3 change = vec3(0.0);
    for (int i = -pairs; i <= pairs; ++i)
    {
        if (i == 0) continue;
        vec2 at = uv + float(i) * stepUV;
        if (any(lessThan(at, margin)) || any(greaterThan(at, 1.0 - margin))) continue;
        float tapOpacity;
        vec4 v = blurVelocity(at, tapOpacity);
        float distancePx = abs(float(i)) * spacing;
        float reach = abs(dot(v.xy, axis));
        float incoming = clamp((reach - distancePx) / width + 0.5, 0.0, 1.0);
        // Reject unrelated vectors even if their projected length is large.
        incoming *= smoothstep(0.8, 0.9, reach / max(v.w, 0.001));
        float dz = (v.z - center.z) / max(0.001, center.z);
        float own = clamp((center.w - distancePx) / width + 0.5, 0.0, 1.0);
        float weight = crossing ? incoming * smoothstep(0.0, 0.02, -dz)
                                : mix(incoming, own, smoothstep(-0.02, 0.02, dz));
        // A faster foreground will be integrated over its own shutter span.
        if (!crossing && v.w > center.w * 1.5 + 0.5) weight *= smoothstep(-0.02, 0.0, dz);
        // Keep background detail visible through a uniformly tinted pane.
        // Opacity changes still carry the full shutter trail at its edges.
        if (min(opacity, tapOpacity) > 0.0)
            weight *= max(smoothstep(0.75, 1.0, opacity), smoothstep(0.0, 0.15, abs(opacity - tapOpacity)));
        change += (textureLod(blur_color, at, 0.0).rgb - base) * weight;
    }
    return base + change * (smoothstep(0.5, 1.0, radius) / float(2 * pairs + 1));
}

bool separatePath(vec4 center, vec2 path)
{
    float radius = length(path);
    if (radius <= 0.5) return false;
    return center.w <= 0.5 || radius > center.w * 1.5 + 0.5 ||
           abs(dot(center.xy, path)) < 0.9 * center.w * radius;
}

void main()
{
    vec2 uv = var_texcoord0;
    vec4 color = textureLod(blur_color, uv, 0.0);
    out_fragColor = color;
    ivec2 tile = ivec2(uv * blur_viewport.xy) / 8;
    vec4 paths = texelFetch(blur_neighbor, tile, 0);
    if (dot(paths.xy, paths.xy) <= 0.25) return;

    float opacity;
    vec4 center = blurVelocity(uv, opacity);
    // Keep the center's shutter length when it shares an axis with a
    // faster foreground. Two crossing objects during a pan need three
    // paths, but never more than 48 taps plus the original color.
    bool own = center.w > 0.5;
    bool first = separatePath(center, paths.xy);
    bool second = separatePath(center, paths.zw);
    int budget = own && first && second ? 8 : 12;
    vec3 result = color.rgb;
    if (own) result = integrate(uv, center, opacity, result, center.xy, false, budget);
    if (second) result = integrate(uv, center, opacity, result, paths.zw, true, budget);
    if (first) result = integrate(uv, center, opacity, result, paths.xy, true, budget);
    out_fragColor.rgb = result;
}
