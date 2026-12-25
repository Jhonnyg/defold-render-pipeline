#version 430
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/lighting.glsl"
#define GI_ACTIVE_WRITE
#include "/drp/features/gi/active.glsl"
layout(std140,set=0,binding=0) uniform CompactSettings {
    vec4 gi_poses[16];
    vec4 gi_gains; // RGB group gains, W proxy count
};
layout(std430,set=2,binding=7) readonly buffer TransferQuadrature { float samples_data[]; };
layout(std430,set=2,binding=8) readonly buffer TransferLight { vec4 light_data[]; };
// Perform the first distance rejection in actors.cp once for all six faces.
// Retain large patches even outside the radius. Their other seven taps
// may be inside. Leave a small margin around the refinement threshold.
bool gi_reachable(uint id) {
    uint a=id*104u;
    vec3 first=vec3(samples_data[a],samples_data[a+1u],samples_data[a+2u]);
    float extent=uintBitsToFloat(graph[graph[31]]);
    float limit=max(extent*extent,(1.02/GI_REFINE_START)*samples_data[a+12u]);
    for(uint i=0u;i<uint(gi_gains.w);++i) {
        vec3 v=first-gi_poses[i*2u].xyz;
        if(dot(v,v)<=limit)return true;
    }
    return false;
}

layout(local_size_x=128) in;
void main(){
    if (gi_reuse != 0u) return;
    uint id=gl_GlobalInvocationID.x;
    if(id>=graph[1])return;
    // A split parent still shades the mesh. Its children already supply
    // the same area to moving objects, so count only their outgoing light.
    if(graph[30]==2u && (graph[surface_record(id)+3u] & 0x01000000u)!=0u) return;
    if(!gi_reachable(id))return;
    vec3 incoming=light_data[id].xyz+gi_mix(id,2u,gi_gains.xyz)+gi_mix(id,0u,gi_gains.xyz);
    // A shadowed patch can still provide long-range light to a proxy.
    if(graph[15]!=0u)incoming+=gi_mix(id,1u,gi_gains.xyz);
    if(any(greaterThan(incoming,vec3(0))))
        gi_ids[atomicAdd(gi_count,1u)]=id;
}
