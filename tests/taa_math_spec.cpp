#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdio>

// Run the actual GLSL selector and depth checks on a nearest-filtered 3x3
// patch. Coordinates are in texels so a unit step is exactly one sample.
struct vec2 {
    float x, y;
    vec2(float x, float y) : x(x), y(y) {}
};
struct vec3 {
    float x, y, z;
    vec3(vec2 uv, float depth) : x(uv.x), y(uv.y), z(depth) {}
};
struct Texel { float r; };
typedef const Texel* sampler2D;
vec2 operator+(vec2 a, vec2 b) { return vec2(a.x + b.x, a.y + b.y); }
vec2 operator-(vec2 a, vec2 b) { return vec2(a.x - b.x, a.y - b.y); }
static int samples;
int indexOf(float u) { return std::max(0, std::min(2, int(u))); }
Texel textureLod(sampler2D source, vec2 uv, float lod) {
    assert(lod == 0);
    ++samples;
    return source[3 * indexOf(uv.y) + indexOf(uv.x)];
}
using std::abs;
float max(float x, float y) { return std::max(x, y); }
float min(float x, float y) { return std::min(x, y); }
float mix(float a, float b, float t) { return a + (b - a) * t; }
float smoothstep(float a, float b, float x) {
    float t = max(0, min(1, (x - a) / (b - a)));
    return t * t * (3 - 2 * t);
}
#include "../drp/features/aa/dilation.glsl"

int main() {
    const vec2 center(1, 1), pixel(1, 1);
    for (int i = 0; i < 9; ++i) {
        Texel depth[9];
        std::fill_n(depth, 9, Texel{1.0f});
        depth[i].r = 0.25f;
        samples = 0;
        vec3 high = nearestSurface(depth, center, pixel, depth[4].r, false);
        assert(samples == 4);
        bool diagonal = (i % 3 != 1 && i / 3 != 1);
        assert(high.x == (diagonal ? 1 : i % 3) && high.y == (diagonal ? 1 : i / 3));
        samples = 0;
        vec3 ultra = nearestSurface(depth, center, pixel, depth[4].r, true);
        assert(samples == 8 && ultra.x == i % 3 && ultra.y == i / 3 && ultra.z == 0.25f);
    }

    Texel tied[9] = {};
    vec3 flat = nearestSurface(tied, center, pixel, 0, true);
    assert(flat.x == 1 && flat.y == 1);
    tied[4].r = 1;
    vec3 edge = nearestSurface(tied, center, pixel, 1, true);
    assert(edge.x == 1 || edge.y == 1); // Axial wins over equally close corners.

    assert(historyTrust(10, 10, 10, 10, 4) == 1);
    assert(historyTrust(5, 10, 10, 10, 0) == 0); // Newly exposed stationary background.
    assert(historyTrust(5, 10, 10, 5, 0) == 1);  // Jitter across a diagonal.
    assert(historyTrust(10, 5, 5, 5, 4) == 0);   // Moving foreground over old background.
    float partial = historyTrust(5, 10, 5, 5, 4);
    assert(partial > 0 && partial < 1);
    assert(historyTrust(5, 10, 5, 5, 0.8f) == 1);
    float medium = historyTrust(5, 10, 5, 5, 2);
    assert(medium > partial && medium < 1);
    std::puts("taa_math_spec: PASS");
}
