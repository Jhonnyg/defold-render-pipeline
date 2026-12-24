#version 430
#include "/drp/features/gi/active.glsl"
#include "/drp/features/gi/graph.glsl"
layout(std430, set=2, binding=8) buffer TransferLight { vec4 light_data[]; };
layout(std140,set=0,binding=0) uniform GiFilter { vec4 gi_eye; vec4 gi_filter_params; };
#include "/drp/features/gi/lighting.glsl"
#include "/drp/features/gi/gloss.glsl"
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

// At grazing angles a reflection stretches along the projected eye
// direction. Keep the kernel narrower across it to preserve the outline.
float footprint(vec2 d, vec2 tangent, float r)
{
    float major = dot(d,tangent);
    float radius = mix(0.66,0.82,smoothstep(0.4,0.84,r));
    return exp2(-0.72135 * (dot(d,d)-0.94*major*major)/(radius*radius));
}

void filter_gloss(uint id, uint row)
{
    vec4 center = light_data[gi_glossy()+id];
    vec2 tangent = unpackSnorm2x16(floatBitsToUint(center.w));
    vec3 n = normalize(unpackSnorm4x8(graph[row+3u]).xyz);
    vec3 a = gi_decode_rgb(center.x);
    vec3 mid = gi_decode_rgb(center.y);
    vec3 b = gi_decode_rgb(center.z);
    vec3 weight = vec3(1.0);
    for (int y=-2;y<=2;++y) {
        for (int x=-2;x<=2;++x) {
            if (x==0 && y==0) continue;
            ivec2 d = ivec2(x,y);
            ivec2 step1 = sign(d);
            uint other = neighbour(row,step1);
            if (other >= gi_receiver_count()) continue;
            float facing = 1.0;
            if (any(notEqual(d,step1))) {
                uint via = surface_record(other);
                facing = alignment(via,n);
                other = neighbour(via,d-step1);
                if (other >= gi_receiver_count()) continue;
            }
            facing *= alignment(surface_record(other),n);
            vec3 w = facing*vec3(footprint(vec2(d),tangent,GI_SMOOTH),
                                 footprint(vec2(d),tangent,GI_MID),
                                 footprint(vec2(d),tangent,GI_ROUGH));
            vec3 value = light_data[gi_glossy()+other].xyz;
            a += w.x*gi_decode_rgb(value.x);
            mid += w.y*gi_decode_rgb(value.y);
            b += w.z*gi_decode_rgb(value.z);
            weight += w;
        }
    }
    // Centroids are dead after gather. The vertex fallback retains raw values.
    light_data[gi_centers()+id] = vec4(gi_encode_rgb(a/weight.x),gi_encode_rgb(mid/weight.y),
                                       gi_encode_rgb(b/weight.z),0.0);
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
    if (gi_filter_params.x == 0.0 || pairs < 2.0 || spread == 0.0) return local;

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
    if (gi_eye.w > 0.0) filter_gloss(id,row);
}
