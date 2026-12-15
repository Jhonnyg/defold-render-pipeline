// The first directional light shares one orthographic map between the
// source solve and visible receivers. Its direction is engine-owned.
int gi_sun()
{
    int count = light_count();
    for (int i=0; i<count; ++i)
        if (int(lights[i].params.x) == LIGHT_DIRECTIONAL) return i;
    return -1;
}

vec3 gi_clip(vec3 p, int index)
{
    vec3 center = uintBitsToFloat(uvec3(graph[23],graph[24],graph[25]));
    vec3 q = (p-center) / uintBitsToFloat(graph[26]);
    vec3 axis = light_normalize(lights[index].direction_range.xyz);
    vec3 up = abs(axis.y)<0.99 ? vec3(0,1,0) : vec3(0,0,1);
    vec3 u = normalize(cross(up,axis));
    return vec3(dot(q,u),dot(q,cross(axis,u)),dot(q,axis));
}

#ifndef GI_DEPTH
uniform sampler2D gi_shadow;

float gi_test(ivec2 pixel, ivec2 size, float z)
{
    float first = texelFetch(gi_shadow,clamp(pixel,ivec2(0),size-1),0).r;
    return z <= first ? 1.0 : 0.0;
}

float gi_visibility(vec3 p, vec3 n, int index)
{
    ivec2 size = textureSize(gi_shadow,0);
    float texel = 1.0 / float(size.x);
    vec3 q = gi_clip(p + n*(1.8*texel*uintBitsToFloat(graph[26])),index)*0.5+0.5;
    if (any(lessThan(q,vec3(0))) || any(greaterThan(q,vec3(1)))) return 1.0;
    vec2 uv = q.xy*vec2(size)-0.5;
    ivec2 base = ivec2(floor(uv));
    vec2 w = fract(uv);
    float z = q.z - 0.45*texel;
    return mix(mix(gi_test(base,size,z),gi_test(base+ivec2(1,0),size,z),w.x),
               mix(gi_test(base+ivec2(0,1),size,z),gi_test(base+ivec2(1,1),size,z),w.x),w.y);
}
#endif
