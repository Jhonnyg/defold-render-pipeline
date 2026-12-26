#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D bloom_source;
uniform sampler2D bloom_detail;
uniform fs_up
{
    // xy: coarse texel size, z: fraction contributed by broader levels.
    vec4 bloom_filter;
};

vec3 tap(vec2 offset)
{
    return textureLod(bloom_source, var_texcoord0 + offset * bloom_filter.xy, 0.0).rgb;
}

void main()
{
    // Normalized tent filter. Mixing instead of summing levels keeps the
    // response to a uniform highlight independent of the pyramid depth.
    vec3 wide = 0.25 * tap(vec2(0, 0))
              + 0.125 * (tap(vec2(-1, 0)) + tap(vec2(1, 0)) + tap(vec2(0, -1)) + tap(vec2(0, 1)))
              + 0.0625 * (tap(vec2(-1, -1)) + tap(vec2(1, -1)) + tap(vec2(-1, 1)) + tap(vec2(1, 1)));
    vec3 detail = textureLod(bloom_detail, var_texcoord0, 0.0).rgb;
    out_fragColor = vec4(mix(detail, wide, bloom_filter.z), 1.0);
}
