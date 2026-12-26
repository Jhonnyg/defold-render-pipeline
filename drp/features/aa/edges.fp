#version 140
// SMAA 1x, adapted from Jimenez et al. See LICENSE.txt in this directory.
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D aa_color;
uniform fs_edges {
    // xy: inverse viewport, z: luma threshold, w: search steps
    vec4 aa_settings;
};

float luma(vec2 uv) {
    // Edge detection uses display-encoded RGB, including on the HDR path.
    return dot(textureLod(aa_color, uv, 0.0).rgb, vec3(0.2126, 0.7152, 0.0722));
}

void main() {
    vec2 uv = var_texcoord0;
    vec2 dx = vec2(aa_settings.x, 0.0);
    vec2 dy = vec2(0.0, aa_settings.y);
    float center = luma(uv);
    vec2 neighbors = vec2(luma(uv - dx), luma(uv - dy));
    vec2 delta = abs(center - neighbors);
    vec2 edges = step(vec2(aa_settings.z), delta);
    if (edges.x + edges.y > 0.0) {
        vec2 opposite = abs(center - vec2(luma(uv + dx), luma(uv + dy)));
        vec2 outer = abs(neighbors - vec2(luma(uv - 2.0 * dx), luma(uv - 2.0 * dy)));
        vec2 peak = max(delta, max(opposite, outer));
        // Suppress weak edges beside a much stronger local contrast.
        edges *= step(vec2(max(peak.x, peak.y)), 2.0 * delta);
    }
    out_fragColor = vec4(edges, 0.0, 0.0);
}
