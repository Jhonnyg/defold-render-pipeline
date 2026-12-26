// The source is exactly four times as wide and high as the destination.
// Each bilinear lookup averages a disjoint 2x2 group of weighted log values.
vec2 drp_reduce_meter(vec2 uv)
{
    vec2 d = 1.0 / vec2(textureSize(exposure_source, 0));
    return 0.25 * (textureLod(exposure_source, uv - d, 0.0).rg
                 + textureLod(exposure_source, uv + vec2(d.x, -d.y), 0.0).rg
                 + textureLod(exposure_source, uv + vec2(-d.x, d.y), 0.0).rg
                 + textureLod(exposure_source, uv + d, 0.0).rg);
}
