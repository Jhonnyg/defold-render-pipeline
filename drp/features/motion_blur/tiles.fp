#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
#include "/drp/features/motion_blur/velocity.glsl"

void main()
{
    ivec2 size = textureSize(blur_depth, 0);
    ivec2 base = ivec2(var_texcoord0 * vec2((size + 7) / 8)) * 8;
    vec4 fastest = vec4(0.0);
    for (int y = 0; y < 8; ++y)
    for (int x = 0; x < 8; ++x)
    {
        ivec2 pixel = min(base + ivec2(x, y), size - 1);
        float opacity;
        vec4 v = blurVelocity((vec2(pixel) + 0.5) / blur_viewport.xy, opacity);
        if (v.w > fastest.w || (v.w == fastest.w && v.z < fastest.z)) fastest = v;
    }
    out_fragColor = fastest;
}
