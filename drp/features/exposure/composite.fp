#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D texture0;
uniform sampler2D bloom_color;
uniform sampler2D exposure_state;
uniform fs_tonemap_uniforms
{
    // x: EV compensation, yzw: linear bloom tint times intensity.
    vec4 hdr_settings;
};

#include "/drp/features/hdr/tonemap.glsl"

void main()
{
#ifdef EDITOR
    discard;
#else
    vec3 scene = texture(texture0, var_texcoord0).rgb;
    if (any(greaterThan(hdr_settings.yzw, vec3(0.0))))
        scene += texture(bloom_color, var_texcoord0).rgb * hdr_settings.yzw;
    vec2 ev = texture(exposure_state, vec2(0.5)).rg;
    float stops = clamp(ev.x + ev.y + hdr_settings.x, -16.0, 16.0);
    out_fragColor = vec4(drp_tonemap(scene, stops), 1.0);
#endif
}
