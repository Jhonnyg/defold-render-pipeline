#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdio>

// Compile the production GLSL curve as C++ to exercise highlight range and
// transfer-function boundaries without maintaining a second implementation.
struct vec3 {
    float x, y, z;
    vec3(float v) : x(v), y(v), z(v) {}
    vec3(float a, float b, float c) : x(a), y(b), z(c) {}
};
struct bvec3 { bool x, y, z; };
vec3 operator+(vec3 a, vec3 b) { return vec3(a.x+b.x,a.y+b.y,a.z+b.z); }
vec3 operator-(vec3 a, vec3 b) { return vec3(a.x-b.x,a.y-b.y,a.z-b.z); }
vec3 operator*(vec3 a, vec3 b) { return vec3(a.x*b.x,a.y*b.y,a.z*b.z); }
vec3 operator/(vec3 a, vec3 b) { return vec3(a.x/b.x,a.y/b.y,a.z/b.z); }
vec3 max(vec3 a, vec3 b) { return vec3(std::max(a.x,b.x),std::max(a.y,b.y),std::max(a.z,b.z)); }
vec3 clamp(vec3 a, vec3 lo, vec3 hi) {
    return vec3(std::min(std::max(a.x,lo.x),hi.x),
                std::min(std::max(a.y,lo.y),hi.y),std::min(std::max(a.z,lo.z),hi.z));
}
vec3 pow(vec3 a, vec3 b) { return vec3(std::pow(a.x,b.x),std::pow(a.y,b.y),std::pow(a.z,b.z)); }
bvec3 lessThanEqual(vec3 a, vec3 b) { return { a.x<=b.x, a.y<=b.y, a.z<=b.z }; }
vec3 mix(vec3 a, vec3 b, bvec3 t) { return vec3(t.x?b.x:a.x,t.y?b.y:a.y,t.z?b.z:a.z); }

#include "../drp/features/hdr/tonemap.glsl"

float max(float x, float y) { return std::max(x, y); }
float clamp(float x, float lo, float hi) { return std::min(std::max(x, lo), hi); }
float dot(vec3 a, vec3 b) { return a.x*b.x + a.y*b.y + a.z*b.z; }
float smoothstep(float lo, float hi, float x) {
    const float t = clamp((x - lo) / (hi - lo), 0, 1);
    return t * t * (3 - 2 * t);
}
using std::abs;
vec3 abs(vec3 v) { return vec3(abs(v.x), abs(v.y), abs(v.z)); }
#include "../drp/features/dof/history.glsl"
#include "../drp/features/bloom/filter.glsl"
#include "../drp/features/exposure/exposure.glsl"
#include "../drp/features/grading/grade.glsl"

using uint = std::uint32_t;
float fract(float x) { return x - std::floor(x); }
#include "../drp/features/film/math.glsl"

static void checkDofHistory() {
    // A small change on a tracked feature should retain the full history
    // budget. The same test applies to partially covered bokeh edges.
    for (float a : {0.01f, 0.25f, 1.0f}) {
        const vec3 base = vec3(0.1f, 0.2f, 0.4f) * a;
        assert(dofHistoryTrust(base, a, base * 1.04f, a, 1) == 1);
        // An independently moving glint changes only the blue channel.
        const vec3 glint = vec3(0.1f, 0.2f, 0.65f) * a;
        assert(dofHistoryTrust(base, a, glint, a, 0) == 0);
        assert(dofHistoryTrust(glint, a, base, a, 0) == 0);
        assert(dofHistoryTrust(base, a, base, a, 32) == 0);
    }
    // A dark edge can uncover a new surface without an RGB difference.
    assert(dofHistoryTrust(vec3(0), 0.5f, vec3(0), 0.65f, 0) == 0);
    float previous = 1;
    for (int i = 0; i <= 100; ++i) {
        float trust = dofHistoryTrust(vec3(0.1f), 1, vec3(0.1f + i * 0.001f), 1, 0);
        assert(trust >= 0 && trust <= previous);
        previous = trust;
    }
    assert(previous == 0);
}

static void checkVignette() {
    assert(drp_vignette(0.5f, 1, 0.5f, 0) == 1);
    assert(drp_vignette(0.501f, 1, 0.5f, 0) == 0);
    assert(drp_vignette(0.75f, 1, 0.5f, 1) == 0.5f);
    for (float softness : {0.0f, 0.25f, 1.0f}) {
        assert(drp_vignette(0, 0.75f, 0.5f, softness) == 1);
        assert(drp_vignette(1, 0.75f, 0.5f, softness) == 0.25f);
        float previous = 1;
        for (int i = 0; i <= 256; ++i) {
            const float distance = i / 256.0f;
            assert(drp_vignette(distance, 0, 0.5f, softness) == 1);
            const float gain = drp_vignette(distance, 0.75f, 0.5f, softness);
            assert(gain >= 0.25f && gain <= previous);
            if (softness == 0) assert(gain == 1 || gain == 0.25f);
            previous = gain;
        }
    }
}

static void checkGrain() {
    for (float y : {0.0f, 0.25f, 0.5f, 0.75f, 1.0f})
        assert(drp_grain_response(y, 0) == 1);
    assert(drp_grain_response(0, 1) == 0 && drp_grain_response(1, 1) == 0);
    assert(drp_grain_response(0.5f, 1) == 1);
    assert(drp_grain_response(0.25f, 1) == 0.75f);
    assert(drp_grain_response(0.75f, 0.5f) == 0.875f);

    const uint size = 256;
    const double count = size * size;
    double sum = 0, squares = 0, horizontal = 0, vertical = 0, temporal = 0;
    int tails = 0;
    for (uint y = 0; y < size; ++y) {
        for (uint x = 0; x < size; ++x) {
            const float noise = drp_grain_sample(x, y, 17);
            assert(noise >= -1 && noise <= 1 && noise == drp_grain_sample(x, y, 17));
            sum += noise;
            squares += noise * noise;
            if (std::abs(noise) > 0.5f) ++tails;
            horizontal += noise * drp_grain_sample(x + 1, y, 17);
            vertical += noise * drp_grain_sample(x, y + 1, 17);
            temporal += noise * drp_grain_sample(x, y, 18);
        }
    }
    // A centered triangular distribution has variance 1/6 and 25% of samples outside ±0.5.
    assert(std::abs(sum / count) < 0.01);
    assert(std::abs(squares / count - 1.0 / 6) < 0.01);
    assert(std::abs(tails / count - 0.25) < 0.01);
    assert(std::abs(horizontal / count) < 0.005 && std::abs(vertical / count) < 0.005);
    assert(std::abs(temporal / count) < 0.005);
}

static void checkDither() {
    // A quarter-code ramp should survive 8-bit rounding in the mean of each column.
    double sum = 0;
    for (int x = 0; x < 256; ++x) {
        const float input = 32 + x * 0.25f;
        double quantized = 0;
        for (int y = 0; y < 256; ++y) {
            const float offset = drp_dither(x, y);
            assert(std::abs(offset) <= 0.5f / 255);
            assert(offset == drp_dither(x, y));
            sum += offset * 255;
            quantized += std::floor(input + offset * 255 + 0.5f);
        }
        assert(std::abs(quantized / 256 - input) < 0.04);
    }
    assert(std::abs(sum / (256 * 256)) < 0.002);
}

static void checkColor(vec3 actual, vec3 expected) {
    assert(std::abs(actual.x - expected.x) < 1e-5f);
    assert(std::abs(actual.y - expected.y) < 1e-5f);
    assert(std::abs(actual.z - expected.z) < 1e-5f);
}

static void checkGrading() {
    const vec3 unit(1), black(0), pivot(0.18f);
    for (vec3 color : {black, pivot, vec3(0.01f, 0.4f, 0.9f), vec3(16, 8, 2)})
        checkColor(drp_grade_linear(color, unit, unit, unit, unit, 1, 1), color);

    // The renderer combines temperature and filter gains before the shader.
    const vec3 warmFilter(1.5f, 1, 0.5f);
    checkColor(drp_grade_linear(vec3(0.4f), warmFilter, unit, unit, unit, 1, 1), vec3(0.6f, 0.4f, 0.2f));
    checkColor(drp_grade_linear(black, unit, unit, unit, unit, 0, 1), pivot);
    checkColor(drp_grade_linear(black, unit, unit, unit, unit, 2, 1), black);
    checkColor(drp_grade_linear(vec3(0.09f, 0.18f, 0.36f), unit, unit, unit, unit, 2, 1),
               vec3(0.045f, 0.18f, 0.72f));
    checkColor(drp_grade_linear(vec3(1, 0, 0), unit, unit, unit, unit, 1, 0), vec3(0.2126f));
    checkColor(drp_grade_linear(vec3(1, 0, 0), unit, unit, unit, unit, 1, 2), vec3(1.7874f, 0, 0));

    // One boosted channel per tonal range isolates both transitions and HDR.
    auto gradeGray = [unit](float gray) {
        return drp_grade_linear(vec3(gray), unit, vec3(2, 1, 1), vec3(1, 2, 1), vec3(1, 1, 2), 1, 1);
    };
    checkColor(gradeGray(0.09f), vec3(0.135f, 0.135f, 0.09f));
    checkColor(gradeGray(0.18f), vec3(0.18f, 0.36f, 0.18f));
    checkColor(gradeGray(0.59f), vec3(0.59f, 0.885f, 0.885f));
    checkColor(gradeGray(4), vec3(4, 4, 8));
}

static void checkLutCoordinates() {
    // Convert back to texel coordinates, with zero at the first pixel center.
    // Test every center and midpoint, including both ends of each blue slice.
    for (int size : {16, 32, 64}) {
        for (int i = 0; i <= 2 * (size - 1); ++i) {
            const float texel = i * 0.5f;
            const float value = texel / (size - 1);
            const float y = drp_lut_v(value, size) * size - 0.5f;
            assert(std::abs(y - texel) < 1e-5f && y >= 0 && y <= size - 1);
            for (int slice = 0; slice < size; ++slice) {
                const int start = slice * size;
                const float x = drp_lut_u(value, slice, size) * (size * size) - 0.5f;
                assert(std::abs(x - (start + texel)) < 0.001f);
                assert(std::floor(x) >= start && std::ceil(x) < start + size);
            }
        }
    }
}

static void checkExposure() {
    const float gray = drp_log_luminance(vec3(0.18f));
    const float dim = drp_log_luminance(vec3(0.18f / 4));
    const float bright = drp_log_luminance(vec3(0.18f * 4));
    assert(std::abs(drp_target_ev(gray, 1, -6, 8)) < 1e-6f);
    assert(std::abs(drp_target_ev(dim, 1, -6, 8) - 2) < 1e-6f);
    assert(std::abs(drp_target_ev(bright, 1, -6, 8) + 2) < 1e-6f);
    // Reduction scales both channels equally. A 3:1 bias shifts the mean by one stop.
    for (float scale : {1.0f, 0.25f, 0.01f}) {
        assert(std::abs(drp_target_ev((3*dim + bright)*scale, 4*scale, -6, 8) - 1) < 1e-6f);
        assert(std::abs(drp_target_ev((dim + 3*bright)*scale, 4*scale, -6, 8) + 1) < 1e-6f);
    }

    const float black = drp_log_luminance(vec3(0));
    const float hot = drp_log_luminance(vec3(65504));
    assert(black == -16 && drp_log_luminance(vec3(-1)) == black);
    assert(std::isfinite(hot) && hot > 15 && hot < 16);
    assert(drp_target_ev(black, 1, -6, 8) == 8);
    assert(drp_target_ev(hot, 1, -6, 8) == -6);
    assert(std::isfinite(drp_target_ev(0, 0, -6, 8)));

    // One brightening half-life and two darkening half-lives over the same interval.
    for (int steps : {1, 2, 30, 60, 120}) {
        const float up = 1 - std::exp2(-1.0f / steps);
        const float down = 1 - std::exp2(-2.0f / steps);
        float rising = -2, falling = 2;
        for (int i = 0; i < steps; ++i) {
            rising = drp_adapt_ev(rising, 2, up, down);
            falling = drp_adapt_ev(falling, -2, up, down);
        }
        assert(std::abs(rising) < 1e-5f && std::abs(falling + 1) < 1e-5f);
    }

    // The RG channels store a multiple of 1/32 EV and a signed residual within half a step.
    for (int i = -16000; i <= 16000; ++i) {
        const float ev = i / 1000.0f;
        const float coarse = drp_coarse_ev(ev);
        const float residual = ev - coarse;
        assert(coarse * 32 == std::round(coarse * 32));
        assert(std::abs(residual) <= 1.0f / 64 && coarse + residual == ev);
    }
}

static void checkBloom() {
    assert(bloomContribution(0, 0, 0) == 0);
    assert(bloomContribution(0.5f, 0, 0) == 1);
    assert(bloomContribution(1, 1, 0) == 0);
    assert(bloomContribution(2, 1, 0) == 0.5f);
    assert(bloomContribution(0.5f, 1, 0.5f) == 0);
    assert(bloomContribution(1, 1, 0.5f) == 0.125f);
    assert(bloomContribution(2, 1, 0.5f) == 0.5f);
    for (float knee : {0.0f, 0.5f, 1.0f}) {
        float previous = 0;
        for (int i = 0; i <= 4096; ++i) {
            float peak = i / 1024.0f;
            float glow = peak * bloomContribution(peak, 1, knee);
            assert(std::isfinite(glow) && previous <= glow && glow <= peak);
            previous = glow;
        }
    }
}

int main() {
    checkBloom();
    checkExposure();
    checkGrading();
    checkLutCoordinates();
    checkDofHistory();
    checkVignette();
    checkGrain();
    checkDither();
    assert(drp_tonemap(vec3(0), 0).x == 0);
    assert(drp_tonemap(vec3(-1), 0).x == 0);
    assert(std::abs(drp_linear_to_srgb(vec3(0.0031308f)).x - 0.04044994f) < 1e-6f);
    assert(std::abs(drp_tonemap(vec3(0.18f), 0).x - 0.5534576f) < 1e-5f);
    assert(drp_tonemap(vec3(2), 0).x > drp_tonemap(vec3(1), 0).x);
    float previous = -1;
    for (int i=0; i<=10000; ++i) {
        const float input = i / 1000.0f;
        const float color = drp_tonemap(vec3(input), 0).x;
        assert(std::isfinite(color) && color >= 0 && color <= 1.000001f);
        assert(color + 1e-6f >= previous);
        assert(std::abs(drp_tonemap(vec3(input), 1).x - drp_tonemap(vec3(input*2), 0).x) < 1e-6f);
        previous = color;
    }
    const float brightest = drp_tonemap(vec3(65504), 16).x;
    assert(std::isfinite(brightest) && std::abs(brightest-1) < 1e-6f);
    std::puts("hdr_math_spec: PASS");
}
