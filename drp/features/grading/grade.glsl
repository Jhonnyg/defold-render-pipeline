// Scene-linear controls. At 18% gray only the midtone gain contributes.
// Smooth transitions sum to one even on very bright HDR pixels.
vec3 drp_grade_linear(vec3 color, vec3 balance, vec3 shadows, vec3 midtones,
                      vec3 highlights, float contrast, float saturation)
{
    vec3 coefficients = vec3(0.2126, 0.7152, 0.0722);
    color = color * balance;
    float y = dot(color, coefficients);
    float low = 1.0 - smoothstep(0.0, 0.18, y);
    float high = smoothstep(0.18, 1.0, y);
    color = color * (shadows * low + midtones * (1.0 - low - high) + highlights * high);

    // Pivot contrast at middle gray. Handle zero explicitly to avoid pow(0,0).
    if (contrast == 0.0)
        return vec3(0.18);
    if (contrast != 1.0)
        color = 0.18 * pow(clamp(color, vec3(0.0), vec3(64.0)) / 0.18, vec3(contrast));
    vec3 gray = vec3(dot(color, coefficients));
    return max(gray + (color - gray) * saturation, vec3(0.0));
}

// Each horizontal N x N tile is one blue slice. Red and green address
// texel centers within the tile so bilinear filtering never crosses a seam.
float drp_lut_u(float red, float slice, float size)
{
    return (slice * size + red * (size - 1.0) + 0.5) / (size * size);
}

float drp_lut_v(float green, float size)
{
    return (green * (size - 1.0) + 0.5) / size;
}
