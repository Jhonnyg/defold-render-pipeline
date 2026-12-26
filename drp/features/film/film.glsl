#include "/drp/features/film/math.glsl"

uniform fs_film
{
    vec4 film_vignette;  // Intensity, radius, softness, grain luminance response.
    vec4 film_center;    // Center in UVs, then aspect-corrected distance scales.
    vec4 film_noise;     // Grain intensity, size in pixels, frame index, dither strength.
};

float drp_film_grain(vec2 pixel, float size, uint frame)
{
    vec2 p = pixel / size;
    uvec2 cell = uvec2(p);
    float a = drp_grain_sample(cell.x, cell.y, frame);
    if (size == 1.0) return a;

    float b = drp_grain_sample(cell.x + 1u, cell.y, frame);
    float c = drp_grain_sample(cell.x, cell.y + 1u, frame);
    float d = drp_grain_sample(cell.x + 1u, cell.y + 1u, frame);
    vec2 f = fract(p);
    vec4 weights = vec4(1.0 - f.x, f.x, 1.0 - f.x, f.x) * vec4(1.0 - f.y, 1.0 - f.y, f.y, f.y);
    // Preserve the variance as the sample moves between lattice points.
    return dot(weights, vec4(a, b, c, d)) * inversesqrt(dot(weights, weights));
}

// Apply once to display sRGB, after any LUT and before backbuffer quantization.
vec3 drp_film(vec3 color, vec2 uv)
{
    if (film_vignette.x > 0.0)
    {
        float distanceFromCenter = length((uv - film_center.xy) * film_center.zw);
        color *= drp_vignette(distanceFromCenter, film_vignette.x, film_vignette.y, film_vignette.z);
    }
    vec2 pixel = floor(gl_FragCoord.xy);
    if (film_noise.x > 0.0)
    {
        float luminance = clamp(dot(color, vec3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
        float grain = drp_film_grain(pixel, film_noise.y, uint(film_noise.z));
        color += vec3(grain * (0.16 * film_noise.x) * drp_grain_response(luminance, film_vignette.w));
    }
    if (film_noise.w > 0.0)
        color += vec3(drp_dither(pixel.x, pixel.y) * film_noise.w);
    return clamp(color, vec3(0.0), vec3(1.0));
}
