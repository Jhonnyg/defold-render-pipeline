#version 140
#include "/drp/features/hdr/tonemap.glsl"
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D drp_debug_texture;
uniform fs_debug_uniforms
{
    // x: 0 = AO visibility, 1 = logarithmic positive view-space depth, 6 = HDR.
    // y: camera far plane for depth normalization. z/w: reserved.
    vec4 drp_debug_settings;
};

void main()
{
#ifdef EDITOR
    discard;
#else
    vec3 data = texture(drp_debug_texture, var_texcoord0).rgb;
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
