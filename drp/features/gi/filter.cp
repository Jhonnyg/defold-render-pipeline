#version 430
#include "/drp/features/gi/active.glsl"
#include "/drp/features/gi/graph.glsl"
layout(std430, set=2, binding=8) buffer TransferLight { vec4 light_data[]; };
#include "/drp/features/gi/lighting.glsl"
layout(local_size_x=64) in;

// Traverse only the baker's connected stencil. A second hop extends
// the kernel to 5x5 without jumping across holes in the surface.
uint neighbour(uint row, ivec2 offset)
{
    uint k = uint(4 + offset.x + 3*offset.y);
    return surface_neighbour(row,k>4u ? k-1u : k);
}

float alignment(uint row, vec3 n)
{
    vec3 m = normalize(unpackSnorm4x8(graph[row+3u]).xyz);
    return smoothstep(0.94,0.997,dot(n,m));
}

// Estimate how much the raw neighbourhood deviates from a smooth ramp.
// Opposite samples cancel the linear part without extra buffer fetches.
float luminance(vec3 rgb)
{
    return dot(rgb, vec3(0.2126, 0.7152, 0.0722));
}

vec3 filter_diffuse(uint id, uint row)
{
    uint base = transfer_receiver_base();
    vec4 center = light_data[base+id];
    vec4 sum = center*2.0;
    float residual = 0.0, pairs = 0.0;
    for (uint k=0u; k<4u; ++k) {
        uint a = surface_neighbour(row,k);
        uint b = surface_neighbour(row,7u-k);
        vec4 left = vec4(0.0), right = vec4(0.0);
        if (a < gi_receiver_count()) left = light_data[base+a];
        if (b < gi_receiver_count()) right = light_data[base+b];
        sum += left + right;
        if (a < gi_receiver_count() && b < gi_receiver_count()) {
            float error = luminance((left.rgb + right.rgb)*0.5 - center.rgb);
            residual += error*error;
            pairs += 1.0;
        }
    }

    vec3 local = sum.rgb / sum.a;
    float mean = luminance(local);
    float variance = residual / max(pairs,1.0);
    float spread = smoothstep(0.01, 0.16, variance / max(mean*mean, 1e-8));
    // Keep thin features and incomplete stencils on the original footprint.
    if (pairs < 2.0 || spread == 0.0) return local;

    vec3 n = normalize(unpackSnorm4x8(graph[row+3u]).xyz);
    // Follow baked neighbours at every hop. There is no spatial lookup
    // across a hole and a change of surface normal shortens the kernel.
    vec4 wide = vec4(0.0);
    for (int y=-3; y<=3; ++y) {
        for (int x=-3; x<=3; ++x) {
            uint other = id;
            ivec2 d = ivec2(x,y);
            float w = exp2(-0.2 * float(x*x + y*y));
            for (int j=0; j<3; ++j) {
                if (all(equal(d,ivec2(0)))) break;
                ivec2 step1 = sign(d);
                other = neighbour(surface_record(other),step1);
                if (other >= gi_receiver_count()) break;
                w *= alignment(surface_record(other),n);
                d -= step1;
            }
            if (other < gi_receiver_count()) wide += w * light_data[base+other];
        }
    }
    return mix(local,wide.rgb/wide.a,spread);
}

void main()
{
    if (gi_reuse == 1u) return;
    uint id = gl_GlobalInvocationID.x;
    if (id >= gi_receiver_count()) return;
    uint row = surface_record(id);
    light_data[id] = vec4(filter_diffuse(id,row),1.0);
}
