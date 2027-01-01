#version 140
#include "/drp/features/hdr/tonemap.glsl"
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D drp_debug_texture;
uniform sampler2D drp_debug_depth;
#include "/drp/features/aa/dilation.glsl"
uniform fs_debug_uniforms
{
    // x selects AO, depth, SMAA edges/weights, raw/dilated motion, HDR,
    // meter/history or DoF radii/tiles. y is the far plane, quality flag
    // or maximum blur radius. zw holds source dimensions.
    vec4 drp_debug_settings;
};

// Horizontal EV scale with a mark per stop and longer marks every four.
// The upper pointer is the metered target and the lower bar follows it.
vec3 exposureScale(vec3 data, vec2 uv)
{
    float ev = (uv.x - 0.5) * 34.0;
    float y = abs(uv.y - 0.5);
    vec3 bg = vec3(0.035, 0.055, 0.085);
    vec3 color = bg;
    if (abs(ev) > 16.25) return bg;
    float tick = floor(ev + 0.5);
    float height = mod(tick, 4.0) == 0.0 ? 0.065 : 0.035;
    if (y < 0.003 || (abs(ev - tick) < 0.025 && y < height))
        color = vec3(0.56, 0.63, 0.72);
    if (abs(ev) < 0.04 && y < 0.19) color = vec3(0.85);
    float current = data.r + data.g;
    float pointer = uv.y > 0.5 ? data.b : current;
    vec3 tint = uv.y > 0.5 ? vec3(1.0, 0.68, 0.2) : vec3(0.2, 0.87, 1.0);
    if (y > 0.09 && y < 0.14 && ev >= min(pointer, 0.0) && ev <= max(pointer, 0.0))
        color = tint * 0.6;
    if (y < 0.16 && abs(ev - pointer) < 0.08) color = tint;
    return color;
}

// One pixel of motion is half brightness. Stationary geometry is black.
vec3 motionColor(vec2 v)
{
    vec3 color = max(v.x, 0.0) * vec3(1,0,0) + max(-v.x, 0.0) * vec3(0,1,1)
               + max(v.y, 0.0) * vec3(0,1,0) + max(-v.y, 0.0) * vec3(1,0,1);
    return color / (1.0 + length(v));
}

void main()
{
#ifdef EDITOR
    discard;
#else
    vec2 uv = var_texcoord0;
    if (drp_debug_settings.x > 4.5 && drp_debug_settings.x < 5.5)
    {
        float depth = textureLod(drp_debug_depth, uv, 0.0).r;
        uv = nearestSurface(drp_debug_depth, uv, 1.0 / drp_debug_settings.zw, depth, drp_debug_settings.y > 0.5).xy;
    }
    vec4 data = textureLod(drp_debug_texture, uv, 0.0);
    if (drp_debug_settings.x > 12.5)
    {
        out_fragColor = vec4(vec3(min(data.g, min(data.b, data.a))), 1.0);
        return;
    }
    if (drp_debug_settings.x > 11.5)
    {
        // Highlight the usable depth range even with large caster padding.
        // Fine contour bands expose silhouette detail and depth discontinuities.
        vec2 tile = uv * drp_debug_settings.zw / drp_debug_settings.y;
        vec2 edge = abs(fract(tile + 0.5) - 0.5) / max(fwidth(tile), vec2(0.00001));
        float grid = 1.0 - smoothstep(0.0, 1.1, min(edge.x, edge.y));
        float z = clamp(data.r, 0.0, 1.0);
        vec3 color = mix(vec3(0.10, 0.27, 0.46), vec3(0.99, 0.88, 0.56), sqrt(1.0 - z));
        color *= 0.93 + 0.07 * cos(z * 125.66);
        if (z >= 1.0) color = vec3(0.035, 0.055, 0.08);
        out_fragColor = vec4(mix(color, vec3(0.25, 0.58, 0.66), grid), 1.0);
        return;
    }
    if (drp_debug_settings.x > 10.5)
    {
        ivec2 size = textureSize(drp_debug_texture, 0);
        vec2 v = texelFetch(drp_debug_texture, min(ivec2(uv * vec2(size)), size - 1), 0).rg;
        out_fragColor = vec4(motionColor(v), 1.0);
        return;
    }
    if (drp_debug_settings.x > 8.5)
    {
        if (drp_debug_settings.x > 9.5)
        {
            ivec2 size = textureSize(drp_debug_texture, 0);
            data.rgb = texelFetch(drp_debug_texture, min(ivec2(var_texcoord0 * vec2(size)), size - 1), 0).rgb;
        }
        vec2 amount = sqrt(clamp(data.rg / max(drp_debug_settings.y, 0.001), 0.0, 1.0));
        vec3 color = amount.x * vec3(1.0, 0.33, 0.04) + amount.y * vec3(0.06, 0.57, 1.0);
        out_fragColor = vec4(color, 1.0);
        return;
    }
    if (drp_debug_settings.x > 7.5)
    {
        out_fragColor = vec4(exposureScale(data.rgb, var_texcoord0), 1.0);
        return;
    }
    if (drp_debug_settings.x > 6.5)
    {
        // Blue stores unweighted log luminance. Middle gray sits at 50%.
        float level = clamp(0.5 + (data.b - log2(0.18)) / 16.0, 0.0, 1.0);
        out_fragColor = vec4(vec3(level), 1.0);
        return;
    }
    if (drp_debug_settings.x > 5.5)
    {
        out_fragColor = vec4(drp_tonemap(data.rgb, 0.0), 1.0);
        return;
    }
    if (drp_debug_settings.x > 3.5)
    {
        vec2 v = data.rg * drp_debug_settings.zw;
        out_fragColor = vec4(motionColor(v), 1.0);
        return;
    }
    if (drp_debug_settings.x > 1.5)
    {
        vec2 axes = drp_debug_settings.x > 2.5 ? 2.0 * vec2(max(data.b, data.a), max(data.r, data.g)) : data.rg;
        out_fragColor = vec4(axes, 0.0, 1.0);
        return;
    }
    float value = data.r;
    if (drp_debug_settings.x > 0.5)
    {
        // Cleared depth is zero (no geometry). Keep it black; positive depths
        // grow brighter with distance. Logarithmic scaling reveals nearby detail.
        value = value > 0.0
            ? log(1.0 + value) / log(1.0 + max(drp_debug_settings.y, 0.001))
            : 0.0;
    }

    // Debug values are displayed directly, without exposure or display gamma.
    // AO is white when unoccluded and dark where geometry blocks ambient light.
    out_fragColor = vec4(vec3(clamp(value, 0.0, 1.0)), 1.0);
#endif
}
