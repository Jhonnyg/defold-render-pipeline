shared vec4 sums[128];

vec3 read_sample(uint i) { return vec3(samples_data[i], samples_data[i+1u], samples_data[i+2u]); }

void main()
{
    uint id = gl_GlobalInvocationID.x, lane = gl_LocalInvocationID.x;
    vec4 value = vec4(0.0);
    if (id < graph[1]) {
        uint offset = id * 104u;
        int sun = gi_sun();
        int spot = gi_spot();
        int count = light_count();
        vec3 radiance = vec3(0.0);
#ifdef GI_DIRECTIONAL_SKY
        vec3 skySum = vec3(0.0);
        uint patchStart = volume_patch(id);
#endif
        for (uint k=0u;k<8u;++k) {
            uint q = offset + 13u*k;
            vec3 p = read_sample(q);
            vec3 g = read_sample(q+3u);
            vec3 n = read_sample(q+6u);
            vec3 irradiance = vec3(0.0);
            for (int i=0;i<count;++i) {
                vec3 incoming, rgb;
                sample_light(i,p,mat4(1.0),incoming,rgb);
                float cosine = max(0.0,dot(n,incoming));
                if (cosine <= 0.0 || dot(g,incoming) <= 0.0) continue;
#ifdef GI_DIRECTIONAL_SKY
                if (i == sun) rgb *= volume_key.rgb * gi_visibility(p+volume_key.w*g,g,i);
#else
                if (i == sun) rgb *= gi_visibility(p,g,i);
#endif
                if (i == spot) rgb *= gi_spot_visibility(p,g,i);
                irradiance += rgb * cosine;
            }
#ifdef GI_DIRECTIONAL_SKY
            vec3 albedo = unpackUnorm4x8(links[patchStart+k]).rgb;
            vec3 sky = sky_at_tap(links[patchStart+8u+k]);
            skySum += sky;
            radiance += albedo * (irradiance/3.14159265 + sky);
#else
            radiance += read_sample(q+9u) * irradiance;
#endif
        }
        value = vec4(radiance * (samples_data[offset+12u]/8.0),0.0);
        light_data[id] = value;
#ifdef GI_DIRECTIONAL_SKY
        light_data[gi_direct_base()+id] = vec4(skySum/8.,1.);
#endif
    }
    sums[lane] = value;
    barrier();
    for (uint stride=64u;stride>0u;stride/=2u) {
        if (lane < stride) sums[lane] += sums[lane+stride];
        barrier();
    }
    if (lane==0u) light_data[graph[1]+gl_WorkGroupID.x] = sums[0];
}
