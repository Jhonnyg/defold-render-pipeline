#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D exposure_source;
uniform sampler2D exposure_previous;
uniform fs_adapt
{
    // xy: min/max automatic EV, zw: fractions to brighten and darken this frame.
    vec4 exposure_settings;
};

#include "/drp/features/exposure/exposure.glsl"
#include "/drp/features/exposure/reduce.glsl"

void main()
{
    vec2 meter = drp_reduce_meter(var_texcoord0);
    float targetEV = drp_target_ev(meter.x, meter.y, exposure_settings.x, exposure_settings.y);
    vec2 history = texture(exposure_previous, vec2(0.5)).rg;
    float ev = drp_adapt_ev(history.x + history.y, targetEV, exposure_settings.z, exposure_settings.w);
    ev = clamp(ev, exposure_settings.x, exposure_settings.y);
    float coarse = drp_coarse_ev(ev);
    out_fragColor = vec4(coarse, ev - coarse, targetEV, 1.0);
}
