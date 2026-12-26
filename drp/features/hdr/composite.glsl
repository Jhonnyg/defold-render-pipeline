// Inputs common to the auto-exposure and color-grading variants of the HDR draw.
// Keep glow in the same scene-linear units as the source until after addition.
vec3 drp_scene_with_bloom(vec2 uv)
{
    vec3 scene = texture(texture0, uv).rgb;
    if (any(greaterThan(hdr_settings.yzw, vec3(0.0))))
        scene += texture(bloom_color, uv).rgb * hdr_settings.yzw;
    return scene;
}

float drp_auto_ev()
{
    vec2 ev = texture(exposure_state, vec2(0.5)).rg;
    return clamp(ev.x + ev.y + hdr_settings.x, -16.0, 16.0);
}
