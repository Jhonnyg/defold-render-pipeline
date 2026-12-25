#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D texture0;
uniform sampler2D bloom_color;
uniform sampler2D exposure_state;
uniform sampler2D grading_lut;
uniform fs_grading_uniforms
{
    vec4 hdr_settings;
    vec4 grading_settings;   // Overall strength, contrast, saturation, LUT strength.
    vec4 grading_balance;    // White balance times RGB filter, automatic EV active.
    vec4 grading_shadows;    // RGB shadow gains, linear controls active.
    vec4 grading_midtones;
    vec4 grading_highlights;
};

#include "/drp/features/hdr/tonemap.glsl"
#include "/drp/features/film/film.glsl"
#include "/drp/features/hdr/composite.glsl"
#include "/drp/features/grading/grade.glsl"

vec3 lookupColor(vec3 rgb)
{
    rgb = clamp(rgb, vec3(0.0), vec3(1.0));
    float size = float(textureSize(grading_lut, 0).y);
    float blue = rgb.b * (size - 1.0);
    float lo = floor(blue);
    float hi = min(lo + 1.0, size - 1.0);
    float v = drp_lut_v(rgb.g, size);
    vec3 a = textureLod(grading_lut, vec2(drp_lut_u(rgb.r, lo, size), v), 0.0).rgb;
    vec3 b = textureLod(grading_lut, vec2(drp_lut_u(rgb.r, hi, size), v), 0.0).rgb;
    return mix(a, b, blue - lo);
}

void main()
{
#ifdef EDITOR
    discard;
#else
    vec3 scene = drp_scene_with_bloom(var_texcoord0);
    float stops = grading_balance.w > 0.5 ? drp_auto_ev() : hdr_settings.x;
    vec3 exposed = max(scene, vec3(0.0)) * exp2(stops);
    bool adjust = grading_shadows.w > 0.5;
    vec3 color = adjust ? drp_grade_linear(exposed, grading_balance.rgb, grading_shadows.rgb,
        grading_midtones.rgb, grading_highlights.rgb, grading_settings.y, grading_settings.z) : exposed;

    // Artist LUTs map display sRGB to display sRGB. No further transfer follows.
    vec3 result = drp_linear_to_srgb(drp_aces_fitted(color));
    // For a LUT alone, combine the two strengths and evaluate the curve once.
    float amount = adjust ? grading_settings.w : grading_settings.w * grading_settings.x;
    if (amount > 0.0)
        result = mix(result, lookupColor(result), amount);
    if (adjust && grading_settings.x < 1.0)
        result = mix(drp_linear_to_srgb(drp_aces_fitted(exposed)), result, grading_settings.x);
    out_fragColor = vec4(drp_film(result, var_texcoord0), 1.0);
#endif
}
