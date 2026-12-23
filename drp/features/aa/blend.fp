#version 140
// SMAA 1x, adapted from Jimenez et al. See LICENSE.txt in this directory.
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D aa_color;
uniform sampler2D aa_weights;
uniform fs_blend {
    vec4 aa_settings;
};

#include "/drp/features/hdr/tonemap.glsl"

vec3 linearColor(vec3 c) {
    return mix(pow((c + 0.055) / 1.055, vec3(2.4)), c / 12.92, lessThanEqual(c, vec3(0.04045)));
}

void main() {
    vec2 uv = var_texcoord0;
    vec2 dx = vec2(aa_settings.x, 0.0);
    vec2 dy = vec2(0.0, aa_settings.y);
    vec4 center = textureLod(aa_color, uv, 0.0);
    vec4 a;
    a.x = textureLod(aa_weights, uv + dx, 0.0).a;
    a.y = textureLod(aa_weights, uv + dy, 0.0).g;
    a.wz = textureLod(aa_weights, uv, 0.0).rb;
    if (dot(a, vec4(1.0)) < 0.00001) {
        out_fragColor = center;
        return;
    }
    bool horizontal = max(a.x, a.z) > max(a.y, a.w);
    vec2 w = horizontal ? a.xz : a.yw;
    vec2 axis = horizontal ? dx : dy;
    // Expand SMAA's two fractional samples so interpolation happens in
    // linear light even though the input contains display-encoded values.
    vec2 k = w * w / (w.x + w.y);
    vec3 rgb = linearColor(center.rgb) * (1.0 - k.x - k.y);
    rgb += linearColor(textureLod(aa_color, uv + axis, 0.0).rgb) * k.x;
    rgb += linearColor(textureLod(aa_color, uv - axis, 0.0).rgb) * k.y;
    out_fragColor = vec4(drp_linear_to_srgb(rgb), center.a);
}
