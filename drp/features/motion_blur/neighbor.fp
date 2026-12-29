#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D blur_tiles;
uniform fs_neighbor { vec4 blur_settings; };

void main()
{
    ivec2 size = textureSize(blur_tiles, 0);
    ivec2 tile = ivec2(var_texcoord0 * vec2(size));
    vec4 fastest = texelFetch(blur_tiles, tile, 0);
    vec4 second = vec4(0.0);
    int radius = int(ceil(blur_settings.y / 8.0));
    for (int y = -radius; y <= radius; ++y)
    for (int x = -radius; x <= radius; ++x)
    {
        ivec2 offset = ivec2(x, y);
        vec4 v = texelFetch(blur_tiles, clamp(tile + offset, ivec2(0), size - 1), 0);
        // Reject tiles that cannot reach this one along the shutter path.
        vec2 gap = max(abs(vec2(offset)) - 1.0, vec2(0.0)) * 8.0;
        if (v.w <= 0.5 || any(greaterThan(gap, abs(v.xy)))) continue;
        // The swept tile must overlap on the perpendicular axis too.
        if (abs(dot(vec2(offset), vec2(-v.y, v.x))) > abs(v.x) + abs(v.y)) continue;
        bool distinct = abs(dot(v.xy, fastest.xy)) < 0.9 * v.w * fastest.w;
        if (v.w > fastest.w || (v.w == fastest.w && v.z < fastest.z))
        {
            if (distinct) second = fastest;
            fastest = v;
        }
        else if (distinct && v.w > second.w) second = v;
    }
    // Store two paths in the same target. The gather checks actual depths
    // per tap, so a nearby fast tile alone cannot obscure a slower surface.
    // Composite the nearer candidate last. A change to the dominant axis
    // during the search can make the runner-up redundant.
    if (abs(dot(fastest.xy, second.xy)) >= 0.9 * fastest.w * second.w) second = vec4(0.0);
    out_fragColor = second.w > 0.5 && second.z < fastest.z
        ? vec4(second.xy, fastest.xy) : vec4(fastest.xy, second.xy);
}
