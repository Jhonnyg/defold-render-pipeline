#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>

typedef unsigned int uint;
struct vec3 {
    float x, y, z;
    vec3(float x, float y, float z) : x(x), y(y), z(z) {}
};
struct vec4 {
    float v[4];
    float operator[](int i) const { assert(i >= 0 && i < 4); return v[i]; }
};
vec3 abs(vec3 v) { return vec3(std::abs(v.x), std::abs(v.y), std::abs(v.z)); }
float max(float x, float y) { return std::max(x, y); }
float min(float x, float y) { return std::min(x, y); }
float smoothstep(float a, float b, float x) {
    assert(a < b);
    float t = max(0, min(1, (x - a) / (b - a)));
    return t * t * (3 - 2 * t);
}
#include "../drp/shaders/shadow_math.glsl"
#include "../drp/shaders/contact_math.glsl"

static bool close_to(float x, float y) { return std::abs(x - y) < 1e-5f; }

int main() {
    // At 3 degrees a 4 m caster gap gives a 20.95 cm wide penumbra
    // (diameter). Changing the sun's virtual position or cascade density
    // must not change its physical width unless it reaches the cost cap.
    const float diameter = 0.05235987756f;
    const float texel = 20.0f / 1022;
    const float radius = drp_shadow_radius(true, diameter, 110, 106, texel, 12);
    assert(close_to(radius * texel, 0.10474369f));
    assert(close_to(radius, drp_shadow_radius(true, diameter, 310, 306, texel, 12)));
    assert(close_to(radius / 2, drp_shadow_radius(true, diameter, 110, 106, 2 * texel, 12)));
    assert(close_to(radius / 4, drp_shadow_radius(true, diameter, 110, 109, texel, 12)));
    assert(drp_shadow_radius(true, diameter, 110, 110, texel, 12) == 0);
    assert(drp_shadow_radius(true, diameter, 110, 111, texel, 12) == 0);
    assert(drp_shadow_radius(true, 0, 110, 105, texel, 12) == 0);
    assert(drp_shadow_radius(true, diameter, 110, 20, texel, 12) == 12);

    // Spotlight at z=0, blocker halfway, receiver footprint 5 cm/texel.
    // The projected radius equals source radius for this arrangement.
    assert(close_to(drp_shadow_radius(false, 0.2f, 10, 5, 0.05f, 12), 4));
    assert(close_to(drp_shadow_radius(false, 0.2f, 10, 8, 0.05f, 12), 1));
    assert(close_to(drp_shadow_radius(false, 0.4f, 10, 8, 0.05f, 12), 2));
    assert(drp_shadow_radius(false, 0.2f, 10, 0, 0.05f, 12) == 12);

    // The default depth bias still admits a blocker 10 cm above a
    // horizontal receiver, including in a 20 m wide sun cascade.
    float bias = drp_shadow_depth_bias(texel, 0.35f, 0);
    assert(close_to(bias, 0.006849315f) && 110 - bias > 109.9f);
    assert(drp_shadow_depth_bias(0.05f, 0.35f, 0) < 0.1f);
    assert(close_to(drp_shadow_depth_bias(texel, 0.35f, 1), 2 * bias));
    assert(close_to(drp_shadow_depth_bias(texel, 0.35f, 100), 3 * bias));
    assert(drp_shadow_depth_bias(texel, 0, 1) == 0);

    // A plane z = 10 + x at a tap with x = 1 for the orthographic
    // projection and x = 0.1 * z for the perspective projection.
    assert(close_to(drp_shadow_plane_depth(true, 10, 1), 11));
    assert(close_to(drp_shadow_plane_depth(false, 10, 1), 10 / 0.9f));
    assert(close_to(drp_shadow_plane_depth(false, 10, -1), 10 / 1.1f));
    assert(std::isfinite(drp_shadow_plane_depth(false, 10, 10)));

    for (int i = 0; i <= 100; ++i) {
        vec3 w = drp_shadow_weights(i / 100.0f);
        assert(w.x >= 0 && w.y >= 0 && w.z >= 0);
        assert(close_to(w.x + w.y + w.z, 1));
    }
    assert(drp_shadow_weights(1).z == drp_shadow_weights(0).y);
    assert(drp_shadow_weights(1).y == drp_shadow_weights(0).x);
    assert(drp_shadow_point_face(vec3(1, 1, 1)) == 0);
    assert(drp_shadow_point_face(vec3(-1, 0, 1)) == 1);
    assert(drp_shadow_point_face(vec3(0, 1, 1)) == 2);
    assert(drp_shadow_point_face(vec3(0, -1, 0)) == 3);
    assert(drp_shadow_point_face(vec3(0, 0, 1)) == 4);
    assert(drp_shadow_point_face(vec3(0, 0, -1)) == 5);

    // At an edge both axes contribute equally. At a corner all three
    // must be valid. A two-texel transition fades the other faces to zero.
    const float width = drp_shadow_face_width(3, 2.0f / 222);
    for (int pixels = 8; pixels <= 1024; ++pixels) {
        float scale = 2.0f / pixels;
        float edge = 1 - drp_shadow_face_width(1, scale);
        assert(std::abs((1 / edge - 1) / scale - 2) < .0001f);
    }
    assert(drp_shadow_face_weight(3, 3, width) == 1);
    assert(close_to(drp_shadow_face_weight(3 - width * .5f, 3, width), .5f));
    assert(drp_shadow_face_weight(3 - 2 * width, 3, width) == 0);
    // Perspective rays moving toward and away from the camera and
    // orthographic rays. No skipped pixels, overshoot or reversed steps.
    for (int d = -12; d <= 12; ++d) {
        for (int span = 1; span <= 200; ++span) {
            float prev = 0;
            for (int i = 1; i <= 14; ++i) {
                float t = drp_contact_parameter(10, float(d), float(span), i / 14.5f, 14.5f);
                assert(t > 0 && t <= 1 && 10 + d*t > 0);
                float pixel = span * t / (10 + d*t);
                // Allow sub-millipixel rounding as clip W approaches zero.
                assert(pixel >= prev && pixel - prev < 1.001f);
                prev = pixel;
            }
        }
    }

    vec4 splits = {{10, 20, 40, 100}};
    assert(drp_shadow_cascade(splits, 4, 10) == 0);
    assert(drp_shadow_cascade(splits, 4, 10.1f) == 1);
    assert(drp_shadow_cascade(splits, 4, 100) == 3);
    assert(drp_shadow_cascade(splits, 4, 101) == 4);
    assert(drp_shadow_cascade(splits, 2, 21) == 2);
    assert(drp_shadow_transition(19, 10, 20, 0.1f) == 0);
    assert(close_to(drp_shadow_transition(19.5f, 10, 20, 0.1f), 0.5f));
    assert(drp_shadow_transition(20, 10, 20, 0.1f) == 1);
    assert(drp_shadow_transition(20, 10, 20, 0) == 0);
    std::puts("shadow_math_spec: PASS");
}
