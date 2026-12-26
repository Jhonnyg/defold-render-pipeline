#version 430
#include "/drp/features/gi/active.glsl"
#include "/drp/features/gi/graph.glsl"
layout(std430, set=2, binding=7) readonly buffer TransferQuadrature { float samples_data[]; };
layout(std430, set=2, binding=8) buffer TransferLight { vec4 light_data[]; };
layout(std430, set=2, binding=12) buffer GiFilterMemory { vec4 memory_data[]; };
layout(std140, set=0, binding=0) uniform GiDenoise {
    vec4 gi_denoise; // Stencil stride, history mode (off, seed, blend), active proxies.
    vec4 gi_poses[16];
};
layout(local_size_x=64) in;

// Squared relative RGB distance. Retain chromatic edges even at equal luminance.
float contrast(vec3 a, vec3 b)
{
    vec3 d = a-b;
    return dot(d,d) / max(max(dot(a,a),dot(b,b)),1e-8);
}

vec3 normal_at(uint row)
{
    return normalize(unpackSnorm4x8(graph[row+3u]).xyz);
}

vec3 patch_value(uint id, uint stride)
{
    return stride == 2u ? light_data[id].xyz : memory_data[id].xyz;
}

// Follow each stencil link. A missing patch or a bend anywhere on the
// path stops the wider kernel from bridging a gap or rounding a corner.
vec4 follow(uint row, uint k, uint stride, vec3 n, vec3 center)
{
    float facing = 1.0;
    float edge = 0.0;
    vec3 value = center;
    for (uint j=0u; j<stride; ++j) {
        uint other = surface_neighbour(row,k);
        if (other >= gi_receiver_count()) return vec4(center,0.0);
        row = surface_record(other);
        facing = min(facing, dot(n,normal_at(row)));
        value = patch_value(other,stride);
        edge = max(edge,contrast(center,value));
    }
    float weight = smoothstep(0.94,0.997,facing);
    weight *= 1.0 - smoothstep(0.0144,0.1225,edge);
    return vec4(value,weight);
}

vec3 spatial(uint id, uint stride)
{
    // Step two reads the original filter. Step four reads ONLY the completed
    // step-two buffer, so workgroups never race with their neighbours.
    vec3 center = patch_value(id,stride);
    uint row = surface_record(id);
    vec3 n = normal_at(row);
    vec3 sum = center * 4.0;
    float total = 4.0;
    for (uint k=0u; k<4u; ++k) {
        vec4 a = follow(row,k,stride,n,center);
        if (a.w == 0.0) continue;
        vec4 b = follow(row,7u-k,stride,n,center);
        // Equal weights for opposite directions preserve a linear gradient.
        float weight = min(a.w,b.w) * (k==1u || k==3u ? 2.0 : 1.0);
        sum += weight * (a.rgb + b.rgb);
        total += 2.0 * weight;
    }
    return sum / total;
}

bool near_proxy(uint id)
{
    if (gi_denoise.z == 0.0) return false;
    vec3 center = vec3(0.0);
    for (uint j=0u; j<8u; ++j) {
        uint p = id*104u + j*13u;
        center += vec3(samples_data[p],samples_data[p+1u],samples_data[p+2u]);
    }
    center *= 0.125;
    float cell = 1.0/uintBitsToFloat(graph[graph[28]+3u]);
    for (uint i=0u; i<uint(gi_denoise.z); ++i) {
        vec4 obj = gi_poses[2u*i];
        float radius = 3.0*obj.w + cell;
        vec3 delta = center - obj.xyz;
        if (dot(delta,delta) < radius*radius) return true;
    }
    return false;
}

void main()
{
    // On RTX 3060 Ti (DX12, driver 610.88), short-circuit && let stride two
    // overwrite the cache on idle frames. Keep both tests eager and let
    // stride four resolve history. See tests/denoise_reuse_dx12.cpp.
    if (all(bvec2(gi_reuse != 0u, gi_denoise.x == 2.0))) return;
    uint id = gl_GlobalInvocationID.x;
    if (id >= gi_receiver_count()) return;
    uint stride = uint(gi_denoise.x);
    vec3 value = spatial(id,stride);
    if (stride == 2u) {
        memory_data[id] = vec4(value,1.0);
        return;
    }

    uint index = gi_receiver_count()+id;
    bool reject = near_proxy(id);
    // Keep the rejection flag for one more frame when a proxy moves away.
    if (!reject && gi_denoise.y > 1.0) {
        vec4 previous = memory_data[index];
        float change = contrast(previous.rgb,value);
        float keep = previous.a * 0.56 * (1.0 - smoothstep(0.0004,0.0144,change));
        value = mix(value,previous.rgb,keep);
    }
    memory_data[index] = vec4(value,reject ? 0.0 : 1.0);
    light_data[id] = vec4(value,1.0);
}
