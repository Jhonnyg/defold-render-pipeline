#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D bloom_source;
uniform fs_down
{
    // xy: sample spacing, z: threshold (negative after extraction), w: knee.
    vec4 bloom_filter;
};

#include "/drp/features/bloom/filter.glsl"

vec3 tap(vec2 offset)
{
    return clamp(textureLod(bloom_source, var_texcoord0 + offset * bloom_filter.xy, 0.0).rgb,
                 vec3(0.0), vec3(65000.0));
}

// Weight four-pixel averages by inverse luminance to suppress isolated
// hot pixels. Normalizing the weights keeps uniform HDR regions unchanged.
vec4 weighted(vec3 color, float weight)
{
    return vec4(color, 1.0) * (weight / (1.0 + dot(color, vec3(0.2126, 0.7152, 0.0722))));
}

void main()
{
    vec3 center = 0.25 * (tap(vec2(-1, -1)) + tap(vec2(1, -1)) + tap(vec2(-1, 1)) + tap(vec2(1, 1)));
    if (bloom_filter.z < 0.0) {
        out_fragColor = vec4(center, 1.0);
        return;
    }

    // Overlapping groups cover a 13-tap footprint on the first reduction.
    vec3 a = tap(vec2(-2, -2)), b = tap(vec2(0, -2)), c = tap(vec2(2, -2));
    vec3 d = tap(vec2(-2,  0)), e = tap(vec2(0,  0)), f = tap(vec2(2,  0));
    vec3 g = tap(vec2(-2,  2)), h = tap(vec2(0,  2)), i = tap(vec2(2,  2));
    vec4 sum = weighted(center, 4.0)
             + weighted(0.25 * (a + b + d + e), 1.0)
             + weighted(0.25 * (b + c + e + f), 1.0)
             + weighted(0.25 * (d + e + g + h), 1.0)
             + weighted(0.25 * (e + f + h + i), 1.0);
    vec3 color = sum.rgb / sum.a;
    float peak = max(color.r, max(color.g, color.b));
    out_fragColor = vec4(color * bloomContribution(peak, bloom_filter.z, bloom_filter.w), 1.0);
}
