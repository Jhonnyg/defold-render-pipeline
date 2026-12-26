#version 140
// SMAA 1x, adapted from Jimenez et al. See LICENSE.txt in this directory.
// Pixel coordinates use texel centers at n + 0.5. Both axes use the same
// line search by transposing the edge channels and sample offsets.
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D aa_edges;
uniform sampler2D aa_lookup;
uniform fs_weights {
    vec4 aa_settings;
};

vec2 edges(vec2 p) {
    return textureLod(aa_edges, p * aa_settings.xy, 0.0).rg;
}

// The first 160x80 slice of AreaTex is all that 1x needs. SearchTex
// occupies the blue channel in the same texture.
vec2 area(vec2 p) {
    return textureLod(aa_lookup, (p + 0.5) / vec2(160.0, 80.0), 0.0).rg;
}

float searchLength(vec2 e, float direction) {
    vec2 p = vec2(32.0, -32.0) * e + vec2(direction > 0.0 ? 33.5 : 0.5, 32.5);
    p = clamp(p, vec2(0.5), vec2(63.5, 15.5));
    return textureLod(aa_lookup, p / vec2(160.0, 80.0), 0.0).b * (255.0 / 127.0);
}

float searchLine(vec2 p, vec2 axis, float direction) {
    // Each bilinear fetch at a quarter/eighth texel offset encodes two
    // steps plus crossing edges. SearchTex disambiguates the final fetch.
    vec2 across = axis.yx;
    float offset = direction < 0.0 ? -0.25 : 1.25;
    vec2 e = vec2(0.0, 1.0);
    for (int i = 0; i < 32; ++i) {
        if (float(i) >= aa_settings.w || e.y <= 0.8281 || e.x > 0.0) break;
        e = edges(p + offset * axis - 0.125 * across);
        if (axis.y > 0.0) e = e.gr;
        offset += direction * 2.0;
    }
    return offset - direction * (3.25 - searchLength(e, direction));
}

vec2 lineWeights(vec2 p, vec2 axis) {
    vec2 across = axis.yx;
    vec2 d = vec2(searchLine(p, axis, -1.0), searchLine(p, axis, 1.0));
    vec2 a = p + d.x * axis;
    vec2 b = p + (d.y + 1.0) * axis;
    vec2 crossing = vec2(dot(edges(a - 0.25 * across), axis),
                         dot(edges(b - 0.25 * across), axis));
    d = abs(round(d));
    vec2 weights = area(16.0 * round(4.0 * crossing) + sqrt(d));
    // Preserve corners by reducing blending near perpendicular edges.
    vec2 nearer = step(d, d.yx);
    vec2 rounding = 0.75 * nearer / (nearer.x + nearer.y);
    vec2 left = vec2(dot(edges(a + across), axis), dot(edges(a - 2.0 * across), axis));
    vec2 right = vec2(dot(edges(b + across), axis), dot(edges(b - 2.0 * across), axis));
    return weights * clamp(1.0 - rounding.x * left - rounding.y * right, 0.0, 1.0);
}

vec2 decodeDiagonal(vec2 e) {
    e.x *= abs(5.0 * e.x - 3.75);
    return round(e);
}

// x = distance, y = whether the pattern continues beyond the search limit.
vec2 searchDiagonal(vec2 p, vec2 direction, bool shifted, out vec2 last) {
    if (shifted) p.x += 0.25;
    vec2 result = vec2(-1.0, 1.0);
    for (int i = 0; i < 16; ++i) {
        if (float(i) >= 0.5 * aa_settings.w || result.y <= 0.9) break;
        p += direction;
        last = edges(p);
        if (shifted) last = decodeDiagonal(last);
        result = vec2(float(i), 0.5 * (last.r + last.g));
    }
    return result;
}

vec2 diagonalArea(vec4 d, vec2 crossing) {
    // An unfinished line has no known crossing edge at that endpoint.
    crossing *= 1.0 - step(vec2(0.9), d.zw);
    return area(vec2(80.0, 0.0) + d.xy + 20.0 * crossing);
}

vec2 diagonalWeights(vec2 p, vec2 e) {
    vec2 weights = vec2(0.0);
    vec4 d = vec4(0.0);
    vec2 last;
    if (e.r > 0.0) {
        d.xz = searchDiagonal(p, vec2(-1.0, 1.0), false, last);
        if (last.g > 0.9) d.x += 1.0;
    }
    d.yw = searchDiagonal(p, vec2(1.0, -1.0), false, last);
    if (d.x + d.y > 2.0) {
        vec2 a = decodeDiagonal(edges(p + vec2(-d.x - 0.75, d.x)));
        vec2 b = decodeDiagonal(edges(p + vec2(d.y + 1.0, -d.y - 0.25)));
        weights += diagonalArea(d, 2.0 * vec2(a.g, b.g) + vec2(a.r, b.r));
    }

    d.xz = searchDiagonal(p, vec2(-1.0), true, last);
    d.yw = vec2(0.0);
    if (edges(p + vec2(1.0, 0.0)).r > 0.0) {
        d.yw = searchDiagonal(p, vec2(1.0), true, last);
        if (last.g > 0.9) d.y += 1.0;
    }
    if (d.x + d.y > 2.0) {
        float a = 2.0 * edges(p - d.x - vec2(1.0, 0.0)).g + edges(p - d.x - vec2(0.0, 1.0)).r;
        vec2 b = edges(p + d.y + vec2(1.0, 0.0));
        weights += diagonalArea(d, vec2(a, 2.0 * b.g + b.r)).gr;
    }
    return weights;
}

void main() {
    vec2 p = floor(var_texcoord0 / aa_settings.xy) + 0.5;
    vec2 e = edges(p);
    vec4 weights = vec4(0.0);
    if (e.g > 0.0) {
        weights.rg = diagonalWeights(p, e);
        if (weights.r + weights.g == 0.0)
            weights.rg = lineWeights(p, vec2(1.0, 0.0));
        else
            e.r = 0.0; // Diagonals have priority over both axial searches.
    }
    if (e.r > 0.0) weights.ba = lineWeights(p, vec2(0.0, 1.0));
    out_fragColor = weights;
}
