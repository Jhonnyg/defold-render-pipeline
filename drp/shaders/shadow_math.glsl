#ifndef DRP_SHADOW_MATH_GLSL
#define DRP_SHADOW_MATH_GLSL

// All distances are positive light-view depths in scene units. Directional
// sources specify their full angular diameter in radians. A local source is
// a disc with the given radius, using the parallel-planes approximation.
float drp_shadow_radius(bool directional, float source, float receiver, float blocker,
                        float texel, float limit)
{
    float gap = max(receiver - blocker, 0.0);
    float spread = directional ? tan(0.5 * source) : source / max(blocker, 0.00001);
    return min(limit, gap * spread / max(texel, 0.000001));
}

// Estimate the plane's depth at each shadow texel center. An orthographic
// ray translates with the tap. A perspective ray pivots about the light.
float drp_shadow_plane_depth(bool directional, float depth, float delta)
{
    if (directional) return depth + delta;
    return depth / max(1.0 - delta / max(depth, 0.00001), 0.5);
}

float drp_shadow_depth_bias(float texel, float multiplier, float slope)
{
    return multiplier * texel * (1.0 + min(slope, 2.0));
}

// Separable quadratic B-spline, evaluated at fractional texel position.
vec3 drp_shadow_weights(float f)
{
    return vec3(0.5 * (1.0 - f) * (1.0 - f), 0.5 + f - f * f, 0.5 * f * f);
}

// Keep this order in sync with views.lua. Ties belong to X, then Y.
uint drp_shadow_point_face(vec3 direction)
{
    vec3 magnitude = abs(direction);
    if (magnitude.x >= magnitude.y && magnitude.x >= magnitude.z)
        return direction.x >= 0.0 ? 0u : 1u;
    if (magnitude.y >= magnitude.z)
        return direction.y >= 0.0 ? 2u : 3u;
    return direction.z >= 0.0 ? 4u : 5u;
}

// On the secondary face, crossing two texels changes the projected
// coordinate ratio from 1 to 1 + 2 * scale. Invert that ratio to find
// the secondary component where blending ends, even for small tiles.
float drp_shadow_face_width(float largest, float scale)
{
    return max(0.000001, largest * (2.0 * scale) / (1.0 + 2.0 * scale));
}

// Each dominant axis receives unit weight. The overlap covers two texels
// in the projected face, so adjacent faces agree across edges and corners.
float drp_shadow_face_weight(float component, float largest, float width)
{
    return 1.0 - smoothstep(0.0, width, largest - component);
}

// Returning count marks receivers past the final cascade.
int drp_shadow_cascade(vec4 splits, int count, float depth)
{
    for (int i = 0; i < count; ++i)
        if (depth <= splits[i]) return i;
    return count;
}

float drp_shadow_transition(float depth, float start, float end_depth, float fraction)
{
    float width = (end_depth - start) * fraction;
    if (width <= 0.0) return 0.0;
    return smoothstep(end_depth - width, end_depth, depth);
}
#endif
