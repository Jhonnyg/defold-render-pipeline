#version 140
#include "/drp/features/hdr/tonemap.glsl"
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D drp_debug_texture;
uniform fs_debug_uniforms
{
    // x: 0 = AO, 1 = depth, 6 = HDR, 7/8 = exposure, 9/10 = DoF radii/tiles.
    // y: camera far plane or maximum blur radius. zw: source dimensions.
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

void main()
{
#ifdef EDITOR
    discard;
#else
    vec3 data = texture(drp_debug_texture, var_texcoord0).rgb;
    if (drp_debug_settings.x > 8.5)
    {
        if (drp_debug_settings.x > 9.5)
        {
            ivec2 size = textureSize(drp_debug_texture, 0);
            data = texelFetch(drp_debug_texture, min(ivec2(var_texcoord0 * vec2(size)), size - 1), 0).rgb;
        }
        vec2 amount = sqrt(clamp(data.rg / max(drp_debug_settings.y, 0.001), 0.0, 1.0));
        vec3 color = amount.x * vec3(1.0, 0.33, 0.04) + amount.y * vec3(0.06, 0.57, 1.0);
        out_fragColor = vec4(color, 1.0);
        return;
    }
    if (drp_debug_settings.x > 7.5)
    {
        out_fragColor = vec4(exposureScale(data, var_texcoord0), 1.0);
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
        out_fragColor = vec4(drp_tonemap(data, 0.0), 1.0);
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
