#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D drp_debug_texture;
uniform sampler2D drp_debug_depth;
#include "/drp/features/aa/dilation.glsl"
uniform fs_debug_uniforms
{
    // x: 0 = AO visibility, 1 = log depth, 2 = RG edges, 3 = RGBA blend weights.
    // 4 = raw motion, 5 = dilated motion. y: depth far plane or Ultra flag.
    // zw: source size.
    vec4 drp_debug_settings;
};

void main()
{
#ifdef EDITOR
    discard;
#else
    vec2 uv = var_texcoord0;
    if (drp_debug_settings.x > 4.5)
    {
        float depth = textureLod(drp_debug_depth, uv, 0.0).r;
        uv = nearestSurface(drp_debug_depth, uv, 1.0 / drp_debug_settings.zw, depth, drp_debug_settings.y > 0.5).xy;
    }
    vec4 data = textureLod(drp_debug_texture, uv, 0.0);
    if (drp_debug_settings.x > 3.5)
    {
        vec2 v = data.rg * drp_debug_settings.zw;
        // One pixel of motion is half brightness. Stationary history is black.
        vec3 color = max(v.x, 0.0) * vec3(1,0,0) + max(-v.x, 0.0) * vec3(0,1,1)
                   + max(v.y, 0.0) * vec3(0,1,0) + max(-v.y, 0.0) * vec3(1,0,1);
        out_fragColor = vec4(color / (1.0 + length(v)), 1.0);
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
