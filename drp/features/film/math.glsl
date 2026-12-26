// The clear region extends to radius. Softness controls how much of the
// remaining distance to a corner is used for the transition.
float drp_vignette(float distanceFromCenter, float intensity, float radius, float softness)
{
    if (distanceFromCenter <= radius) return 1.0;
    float width = (1.0 - radius) * softness;
    float amount = width > 0.0 ? smoothstep(0.0, width, distanceFromCenter - radius) : 1.0;
    return 1.0 - intensity * amount;
}

// Mix integer lattice coordinates and a bounded frame index. Adding two
// uniform halves gives a centered triangular distribution, with fewer
// extreme samples than uniform white noise.
float drp_grain_sample(uint x, uint y, uint frame)
{
    uint h = x * 1597334677u + y * 3812015801u + frame * 2798796415u + 12345u;
    h = (h ^ (h >> 16u)) * 2246822519u;
    h = (h ^ (h >> 13u)) * 3266489917u;
    h ^= h >> 16u;
    return float((h & 65535u) + (h >> 16u)) / 65535.0 - 1.0;
}

float drp_grain_response(float luminance, float response)
{
    float midtones = 4.0 * luminance * (1.0 - luminance);
    return 1.0 + response * (midtones - 1.0);
}

// Interleaved gradient noise (Jimenez). The threshold stays fixed in pixel
// space, spans one 8-bit code at full strength and is shared by R, G and B.
float drp_dither(float x, float y)
{
    float threshold = fract(52.9829189 * fract(0.06711056 * x + 0.00583715 * y));
    return (threshold - 0.5) / 255.0;
}
