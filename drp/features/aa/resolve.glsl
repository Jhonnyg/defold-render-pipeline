in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D taa_color;
uniform sampler2D taa_depth;
uniform sampler2D taa_history;
#ifdef TAA_MOTION
uniform sampler2D taa_motion;
#endif
uniform fs_taa {
    mat4 taa_reprojection; // current unjittered clip to previous unjittered clip
    vec4 taa_projection;   // projection rows 2 and 3, columns 2 and 3
    vec4 taa_viewport;     // reciprocal dimensions, jitter in UV units
    vec4 taa_settings;     // warm-up weight, HDR flag, moving history weight limit
};

// Clip in YCoCg. Compress HDR highlights for the blend and undo it before
// tone mapping. LDR input is already display encoded.
vec3 workingColor(vec3 rgb) {
    vec3 c = max(rgb, vec3(0.0));
    float y = dot(c, vec3(0.25, 0.5, 0.25));
    return vec3(y, (c.r - c.b) * 0.5, c.g - y) / (1.0 + taa_settings.y * y);
}

vec3 sceneColor(vec3 v) {
    vec3 c = vec3(v.x + v.y - v.z, v.x + v.z, v.x - v.y - v.z);
    return max(c, vec3(0.0)) / max(1.0 - taa_settings.y * v.x, 0.0001);
}

float viewDepth(float z) {
    vec4 p = taa_projection;
    return min(65000.0, abs((p.y - z * p.w) / (p.x - z * p.z)));
}

void main() {
    vec2 uv = var_texcoord0;
    vec2 pixel = taa_viewport.xy;
    vec2 jitter = taa_viewport.zw;
    vec3 current = textureLod(taa_color, uv, 0.0).rgb;
    float z = textureLod(taa_depth, uv, 0.0).r * 2.0 - 1.0;
    float depth = viewDepth(z);
    out_fragColor = vec4(current, depth);
    if (taa_settings.x <= 0.0) return;

    vec2 oldUV;
    float expected;
#ifdef TAA_MOTION
    vec4 velocity = textureLod(taa_motion, uv, 0.0);
    // Only the surface visible in the color pass may override camera motion.
    if (velocity.a > 0.0 && abs(velocity.a - depth) <= max(depth * 0.005, 0.001)) {
        if (velocity.b <= 0.0) return;
        oldUV = uv - velocity.rg;
        expected = velocity.b;
    } else
#endif
    {
        // Camera-only fallback for uncovered samples and the sky.
        vec4 prev = taa_reprojection * vec4((uv - jitter) * 2.0 - 1.0, z, 1.0);
        if (prev.w <= 0.0 || abs(prev.z) > prev.w * 1.00001) return;
        oldUV = (prev.xy / prev.w) * 0.5 + 0.5 + jitter;
        expected = viewDepth(prev.z / prev.w);
    }
    if (any(lessThan(oldUV, pixel * 0.5)) || any(greaterThan(oldUV, 1.0 - pixel * 0.5))) return;

    float motion = length((oldUV - uv) / pixel);
    vec4 old = textureLod(taa_history, oldUV, 0.0);
    float delta = abs(old.a - expected) / max(expected, 0.001);
    float trust = 1.0 - smoothstep(0.01, 0.06, delta);
    // Stationary silhouette pixels repeatedly cross the depth discontinuity
    // because of jitter. Let neighborhood clipping handle those samples.
    trust = mix(1.0, trust, smoothstep(0.05, 0.7, motion));
    if (trust <= 0.0) return;

    vec3 center = workingColor(current);
    vec3 lo = center;
    vec3 hi = center;
    vec3 sum = vec3(0.0);
    vec3 squares = vec3(0.0);
    for (int y = -1; y <= 1; ++y) {
        for (int x = -1; x <= 1; ++x) {
            vec3 c = workingColor(textureLod(taa_color, uv + vec2(float(x), float(y)) * pixel, 0.0).rgb);
            lo = min(lo, c);
            hi = max(hi, c);
            sum += c;
            squares += c * c;
        }
    }

    vec3 mean = sum / 9.0;
    vec3 sigma = sqrt(max(squares / 9.0 - mean * mean, vec3(0.0)));
    vec3 radius = sigma * mix(2.0, 1.25, smoothstep(0.0, 3.0, motion));
    lo = max(lo, min(center, mean - radius));
    hi = min(hi, max(center, mean + radius));
    vec3 history = clamp(workingColor(old.rgb), lo, hi);
    // Let stable coverage converge over several cycles. Respond faster when
    // the camera moves or the current neighborhood no longer matches history.
    float change = abs(mean.x - history.x) / (sigma.x + 0.05);
    float reactive = max(smoothstep(0.0, 0.75, motion), smoothstep(1.0, 2.0, change));
    float weight = min(taa_settings.x, mix(1.0, taa_settings.z, reactive));
    // Limit residual trails from transparency and other untracked changes.
    float disagreement = abs(center.x - history.x) / max(0.04, hi.x - lo.x);
    weight = min(weight, mix(1.0, 0.67, smoothstep(0.55, 1.0, disagreement)));
    weight *= trust * mix(1.0, 0.6, smoothstep(0.0, 16.0, motion));
    out_fragColor = vec4(sceneColor(mix(center, history, weight)), depth);
}
