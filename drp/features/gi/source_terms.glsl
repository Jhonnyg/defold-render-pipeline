#include "/drp/features/gi/active.glsl"
#include "/drp/features/gi/source_blocks.glsl"

vec3 read_sample(uint i) { return vec3(samples_data[i], samples_data[i+1u], samples_data[i+2u]); }

// A ball illuminates the static patches. The existing group reduction and
// 128-link gather then carry their reflected radiance to other surfaces.
vec3 gi_emitter_diffuse(uint site, vec3 p, vec3 g, vec3 n)
{
    vec3 incoming = vec3(0.0);
    float extent = uintBitsToFloat(graph[graph[31]]);
    for (uint i = 0u; i < uint(gi_transfer.x); ++i) {
        if (gi_emission[i].w == 0.0) continue;
        vec4 obj = gi_poses[2u*i];
        vec3 delta = obj.xyz - p;
        float ds = dot(delta, delta);
        if (ds < 1e-8 || ds >= extent*extent || dot(g,delta) <= 0.0) continue;
        float w = gi_disk_weight(dot(n,delta)*inversesqrt(ds),obj.w*obj.w,ds,extent);
        if (w > 0.0) incoming += gi_emission[i].rgb * (w * gi_contact(site,p,g,obj));
    }
    return incoming; // Irradiance / pi, before receiver albedo.
}

void main()
{
    if (gi_reuse != 0u) return;
    uint id = gl_GlobalInvocationID.x;
    vec4 value = vec4(0.0);
    if (id < graph[1]) {
        uint offset = id * 104u;
        int sun = gi_sun();
        int spot = gi_spot();
        int count = gi_transfer.y > 0.0 ? 0 : light_count();
        vec3 radiance = vec3(0.0);
        vec3 reflectance = vec3(0.0);
        vec3 direct = vec3(0.0);
        vec3 center = vec3(0.0);
#ifdef GI_DIRECTIONAL_SKY
        vec3 skySum = vec3(0.0);
        uint patchStart = volume_patch(id);
#endif
        for (uint k=0u;k<8u;++k) {
            uint q = offset + 13u*k;
            vec3 p = read_sample(q);
            center += p;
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
            if (gi_transfer.x > 0.0) {
                vec3 emitted = gi_emitter_diffuse(id,p,g,n);
                direct += emitted;
                // The sample stores albedo / pi. Convert back to irradiance
                // only on the leg that feeds the group reduction.
                irradiance += emitted * (3.14159265 * gi_transfer.z);
            }
#ifdef GI_DIRECTIONAL_SKY
            vec3 albedo = unpackUnorm4x8(links[patchStart+k]).rgb;
            vec3 sky = sky_at_tap(links[patchStart+8u+k]);
            if (gi_transfer.y > 0.0) sky = vec3(0.0);
            skySum += sky;
            radiance += albedo * (irradiance/3.14159265 + sky);
#else
            vec3 diffuse = read_sample(q+9u);
            radiance += diffuse * irradiance;
            if (gi_transfer.w > 1.0) reflectance += diffuse;
#endif
        }
#ifdef GI_DIRECTIONAL_SKY
        direct += skySum;
#endif
        if (gi_eye.w > 0.0) {
            light_data[gi_centers()+id] = vec4(center/8.0, 1.0);
        } else if (gi_eye.w < 0.0) {
            // Before area weighting. A ray sees radiance, not integrated power.
            vec3 outgoing = radiance/8.0 + gi_mix(id,2u,gi_gains.xyz);
            light_data[gi_centers()+id] = vec4(outgoing, 1.0);
        }
        value = vec4(radiance * (samples_data[offset+12u]/8.0),0.0);
        light_data[id] = value;
        if (gi_transfer.w > 1.0) {
#ifdef GI_DIRECTIONAL_SKY
            reflectance = unpackUnorm4x8(links[patchStart+16u]).rgb;
#else
            reflectance *= 3.14159265/8.0;
#endif
            // RGB8 fits exactly in the otherwise unused float. Store a
            // number rather than bitcasting into a subnormal float.
            light_data[id].w = float(packUnorm4x8(vec4(clamp(reflectance,0.0,1.0),0.0)));
        }
        // Reconstruct the direct footprint with the same surface weights
        // as the other direct lighting, including when bounce is disabled.
        light_data[gi_direct_base()+id] = vec4(gi_mix(id,0u,gi_gains.xyz) + direct/8.0, 0.0);
    }
    gi_source_block(value);
}
