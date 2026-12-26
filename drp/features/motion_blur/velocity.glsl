#include "/drp/shaders/motion.glsl"

uniform sampler2D blur_depth;
uniform sampler2D blur_motion;
uniform fs_blur {
    mat4 blur_reprojection;
    vec4 blur_projection; // projection depth coefficients
    vec4 blur_viewport;   // full dimensions and scene jitter in UV
    vec4 blur_settings;   // half shutter fraction, radius limit, model motion, unused
};

// XY is the half-exposure displacement in pixels. Z is positive view depth.
// W is the length of XY. Match against the visible surface before trusting
// the optional model pass, which has its own depth buffer.
vec4 blurVelocity(vec2 uv, out float opacity)
{
    opacity = 0.0;
    float z = textureLod(blur_depth, uv, 0.0).r * 2.0 - 1.0;
    float depth = drp_motion_depth(blur_projection, z);
    vec2 stable = uv - blur_viewport.zw;
    vec4 prev = drp_previous_clip(blur_reprojection, uv, blur_viewport.zw, z);
    vec2 delta = vec2(0.0);
    if (prev.w > 0.0 && abs(prev.z) <= prev.w * 1.00001)
        delta = stable - (prev.xy / prev.w * 0.5 + 0.5);
    if (blur_settings.z > 0.5)
    {
        vec4 model = textureLod(blur_motion, uv, 0.0);
        if (model.a < 0.0 && -model.a <= depth * 1.005)
        {
            opacity = max(model.b, 0.0);
            depth = -model.a;
            delta = model.b > 0.0 ? model.rg : vec2(0.0);
        }
        else if (drp_motion_matches(model, depth))
            delta = model.b > 0.0 ? model.rg : vec2(0.0);
    }
    vec2 travel = delta * blur_viewport.xy * blur_settings.x;
    float radius = length(travel);
    float limit = min(radius, blur_settings.y);
    return vec4(travel * (limit / max(radius, 0.00001)), depth, limit);
}
