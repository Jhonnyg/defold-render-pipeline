#version 140
#include "/drp/features/dof/history.glsl"
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D dof_source;
uniform sampler2D dof_history;
uniform sampler2D dof_guide;
uniform sampler2D dof_previous;
uniform sampler2D dof_motion;
uniform fs_temporal {
    mat4 dof_reprojection; // stable current clip to stable previous clip
    vec4 dof_viewport;     // full width, height, projection m22 and m23
    vec4 dof_jitter;       // current and previous raster offsets in UV
    vec4 dof_field;        // field sign, history weight, model motion, unused
};

vec4 surfaceMotion(ivec2 p, float depth)
{
    // Only use velocities from the same visible surface. Negative B means
    // this model has no preceding pose and must not inherit history.
    ivec2 last = textureSize(dof_motion, 0) - 1;
    float error = max(0.001, depth * 0.005);
    vec4 best = vec4(0.0);
    for (int y = 0; y < 2; ++y)
    for (int x = 0; x < 2; ++x)
    {
        vec4 v = texelFetch(dof_motion, min(p * 2 + ivec2(x, y), last), 0);
        float delta = abs(v.a - depth);
        if (v.a > 0.0 && delta < error)
        {
            best = v;
            error = delta;
        }
    }
    return best;
}

void main()
{
    ivec2 size = textureSize(dof_source, 0);
    ivec2 p = ivec2(var_texcoord0 * vec2(size));
    vec4 current = texelFetch(dof_source, p, 0);
    out_fragColor = current;
    if (dof_field.y <= 0.0 || current.a <= 0.0001) return;

    bool front = dof_field.x < 0.0;
    vec4 guide = texelFetch(dof_guide, p, 0);
    float depth = front ? guide.r : guide.g;
    float radius = front ? guide.b : guide.a;
    vec2 pixel = vec2(p) + 0.5;
    vec2 uv = pixel * 2.0 / dof_viewport.xy;
    vec2 previousUV;
    float expected;
    vec4 velocity = vec4(0.0);
    if (dof_field.z > 0.0) velocity = surfaceMotion(p, depth);
    if (velocity.a > 0.0)
    {
        if (velocity.b <= 0.0) return;
        previousUV = uv - dof_jitter.xy - velocity.rg + dof_jitter.zw;
        expected = velocity.b;
    }
    else
    {
        float z = dof_viewport.w / depth - dof_viewport.z;
        vec4 old = dof_reprojection * vec4((uv - dof_jitter.xy) * 2.0 - 1.0, z, 1.0);
        if (old.w <= 0.0 || abs(old.z) > old.w * 1.0001) return;
        previousUV = 0.5 * (old.xy / old.w + 1.0) + dof_jitter.zw;
        // Input clip coordinates used w = 1. The transformed w is
        // previous depth divided by current depth.
        expected = old.w * depth;
    }

    vec2 previousPixel = previousUV * dof_viewport.xy * 0.5;
    if (any(lessThan(previousPixel, vec2(0.5))) ||
        any(greaterThan(previousPixel, vec2(size) - 0.5))) return;
    vec4 before = texelFetch(dof_previous, ivec2(previousPixel), 0);
    float depthError = abs((front ? before.r : before.g) - expected) / max(expected, 0.001);
    float radiusError = abs((front ? before.b : before.a) - radius);
    float trust = (1.0 - smoothstep(0.005, 0.025, depthError))
                * (1.0 - smoothstep(0.25, 1.5, radiusError));
    if (trust <= 0.0) return;

    vec4 history = textureLod(dof_history, previousPixel / vec2(size), 0.0);
    trust *= dofHistoryTrust(current.rgb, current.a, history.rgb, history.a, length(previousPixel - pixel));
    if (trust <= 0.0) return;

    // Constrain the accumulated premultiplied HDR color AND its coverage.
    vec4 lo = current;
    vec4 hi = current;
    for (int y = -1; y <= 1; ++y)
    for (int x = -1; x <= 1; ++x)
    {
        vec4 c = texelFetch(dof_source, clamp(p + ivec2(x, y), ivec2(0), size - 1), 0);
        lo = min(lo, c);
        hi = max(hi, c);
    }
    // Outside the originating field, the surface behind the spill may
    // move differently. Keep the current frame dominant there.
    trust *= mix(0.25, 1.0, smoothstep(0.5, 2.0, radius));
    out_fragColor = mix(current, clamp(history, lo, hi), dof_field.y * trust);
}
