// Nearest-filtered, clamp-to-edge scene depth, with near at zero. Keep the
// center on ties, then prefer axial neighbors over diagonals.
vec3 nearerSample(sampler2D source, vec3 best, vec2 uv) {
    float depth = textureLod(source, uv, 0.0).r;
    return depth < best.z ? vec3(uv, depth) : best;
}

vec3 nearestDiagonal(sampler2D source, vec3 best, vec2 uv, vec2 pixel) {
    vec2 other = vec2(pixel.x, -pixel.y);
    best = nearerSample(source, best, uv - pixel);
    best = nearerSample(source, best, uv + pixel);
    best = nearerSample(source, best, uv - other);
    return nearerSample(source, best, uv + other);
}

vec3 nearestSurface(sampler2D source, vec2 uv, vec2 pixel, float center, bool ultra) {
    vec3 best = vec3(uv, center);
    vec2 dx = vec2(pixel.x, 0.0);
    vec2 dy = vec2(0.0, pixel.y);
    best = nearerSample(source, best, uv - dx);
    best = nearerSample(source, best, uv + dx);
    best = nearerSample(source, best, uv - dy);
    best = nearerSample(source, best, uv + dy);
    if (ultra) best = nearestDiagonal(source, best, uv, pixel);
    return best;
}

// All depths here are linear and in the previous camera's view space.
float depthConfidence(float relativeError) {
    return 1.0 - smoothstep(0.01, 0.06, relativeError);
}

float historyTrust(float oldDepth, float center, float front, float closest, float motion) {
    // Subpixel motion still needs foreground coverage at silhouette edges.
    // Beyond one pixel, reduce it to avoid pulling color into the background.
    float surface = depthConfidence(abs(oldDepth - center) / max(center, 0.001));
    float coverage = depthConfidence(abs(oldDepth - front) / max(front, 0.001));
    float moving = max(surface, mix(1.0, 0.6, smoothstep(1.0, 3.0, motion)) * coverage);
    // Jitter can switch a stationary pixel between surfaces. A previous
    // occluder in front of the entire neighborhood is a disocclusion even
    // when the newly revealed surface has zero velocity.
    float plausible = depthConfidence((closest - oldDepth) / max(closest, 0.001));
    return min(plausible, mix(1.0, moving, smoothstep(0.05, 0.7, motion)));
}
