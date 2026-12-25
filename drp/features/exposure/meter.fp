#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D exposure_source;
uniform fs_meter
{
    vec4 exposure_settings; // x: center weight
};

#include "/drp/features/exposure/exposure.glsl"

float sampleLog(vec2 offset)
{
    vec2 uv = var_texcoord0 + offset * (0.25 / 64.0);
    return drp_log_luminance(textureLod(exposure_source, uv, 0.0).rgb);
}

void main()
{
    // One 64x64 pass samples a regular 128x128 grid over the entire scene.
    float logY = 0.25 * (sampleLog(vec2(-1, -1)) + sampleLog(vec2(1, -1))
                       + sampleLog(vec2(-1,  1)) + sampleLog(vec2(1,  1)));
    vec2 delta = var_texcoord0 - 0.5;
    float weight = mix(1.0, exp2(-16.0 * dot(delta, delta)), exposure_settings.x);
    out_fragColor = vec4(weight * logY, weight, logY, 1.0);
}
