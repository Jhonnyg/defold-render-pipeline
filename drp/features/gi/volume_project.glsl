layout(local_size_x=32) in;
shared vec4 red[32], green[32], blue[32], sky[32];
shared float valid[32];

vec3 patch_radiance(uint id) {
    uint q=id*104u;
    vec3 direct=light_data[id].rgb/max(samples_data[q+12u],1e-9);
    // Mixed fixed fixtures have separate outgoing light.
    direct+=gi_mix(id,2u,gi_gains.xyz);
    // A multi-bounce solve already included the reflected radiance in
    // the outgoing source. Keep the legacy extra gather only for mode 1.
    if(gi_volume_options.y!=1.0) return direct;

    // The first pass already includes each tap's directional skylight
    // and textured albedo. Reflect only the gather for the second bounce.
    uint patchStart=volume_patch(id);
    vec3 albedo=unpackUnorm4x8(links[patchStart+16u]).rgb;
    vec3 incident=light_data[transfer_receiver_base()+id].rgb;
    return direct+albedo*incident;
}

#ifdef GI_VOLUME_SCATTER
vec3 local_fill(uint site,uint start);
#else
vec3 local_fill(uint site,uint start) { return volume_fill.rgb; }
#endif

// Project radiance into the L1 polynomial for normalized diffuse irradiance.
// A uniform sphere average of L(w)*(1+2*dot(n,w)) includes the cosine convolution.
void main() {
    uint site=gl_WorkGroupID.x, lane=gl_LocalInvocationID.x;
    uint start=8u+129u*site;
    bool directional=gi_volume_options.y>.5;
    // Invalid probes are given zero weight in the receiver. Store zeros
    // so speculative loads during interpolation cannot read stale data.
    if(links[start+1u]==0u) {
        if(lane<5u) field[5u*site+lane]=vec4(0);
        return;
    }
    vec4 r=vec4(0),g=vec4(0),b=vec4(0),s=vec4(0);
    float count=0.0;
    for(uint k=lane;k<96u;k+=32u) {
        uint id=links[start+33u+k];
        if(id==0xfffffffeu) continue;
        float y=1.0-(float(k)*2.0+1.0)/96.0;
        float a=float(k)*2.39996323;
        float radius=sqrt(1.0-y*y);
        vec3 dir=vec3(radius*cos(a),y,radius*sin(a));
        vec4 basis=vec4(1.0,2.0*dir);
        count+=1.0;
        vec3 radiance;
        if(id==0xffffffffu) {
            if(!directional) { s+=basis;continue; }
            // Only misses see the sky. The broad sky lobe follows the sun.
            // Direct sunlight stays in the scene's shadowed lighting pass.
            radiance=volume_daylight(dir);
        } else if(id<graph[1]) {
            radiance=patch_radiance(id);
        } else continue;
        r+=radiance.r*basis; g+=radiance.g*basis; b+=radiance.b*basis;
    }
    red[lane]=r; green[lane]=g; blue[lane]=b; sky[lane]=s; valid[lane]=count;
    barrier();
    for(uint stepSize=16u;stepSize>0u;stepSize/=2u) {
        if(lane<stepSize) {
            red[lane]+=red[lane+stepSize]; green[lane]+=green[lane+stepSize];
            blue[lane]+=blue[lane+stepSize]; sky[lane]+=sky[lane+stepSize];
            valid[lane]+=valid[lane+stepSize];
        }
        barrier();
    }
    if(lane==0u) {
        float inv=1.0/max(valid[0],1.0);
        uint o=5u*site;
        field[o]=red[0]*inv; field[o+1u]=green[0]*inv; field[o+2u]=blue[0]*inv;
        field[o+3u]=sky[0]*inv*gi_gains.x;
        uint flags=links[start+2u];
        field[o+4u]=directional ? vec4(local_fill(site,start),0) :
            vec4(float(flags&1u),float((flags>>1u)&1u),float((flags>>2u)&1u),0.0);
    }
}
