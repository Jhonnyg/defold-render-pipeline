#version 430
#include "/drp/features/gi/active.glsl"
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/lighting.glsl"
#include "/drp/features/gi/probe_layout.glsl"
#include "/drp/features/gi/gloss.glsl"
layout(std430, set=2, binding=8) buffer TransferLight { vec4 light_data[]; };
layout(local_size_x=64) in;

uniform GiProbeSky { vec4 gi_probe_sky; vec4 gi_probe_range; };

// Each half-word is a first-hit patch or a miss (0xffff). Never treat
// unmapped geometry as open sky. RPL2 records escapes independently.
vec3 outgoing(uint id)
{
    if (id >= graph[1]) return vec3(0.0);
    return light_data[gi_outgoing_base()+id].rgb;
}

// Each word combines a patch index and its multiplicity in the original
// 64 samples. Empty lists still get their independent sky term.
vec3 weighted_radiance(uint offsets, uint texels, uint id)
{
    uint first = graph[offsets+id];
    uint end = graph[offsets+id+1u];
    uint refs = offsets + texels + 1u;
    vec3 sum = vec3(0.0);
    for (uint j = first; j < end; ++j) {
        uint ref = graph[refs+j];
        sum += outgoing(ref & 65535u) * float(ref >> 16u);
    }
    return sum;
}

void main()
{
    if (gi_reuse != 0u) return;
    // A probe update range may end within a workgroup.
    if (gl_GlobalInvocationID.x >= uint(gi_probe_range.y)) return;
    uint index = gl_GlobalInvocationID.x;
    uint base = gi_probe_base();
    uint count = graph[base+1u];
    uint tail = gi_probe_tail(base,count);
    bool depth = graph[base] == GI_PROBE_DEPTH;
    uint flags = 0u;
    if (depth) flags = graph[tail];
    bool emission = graph[base] == GI_PROBE_EMISSION || (flags & 1u) != 0u;
    // Dispatch base faces first, followed by the packed polished range.
    uint broad = uint(gi_probe_range.z);
    bool polished = index >= broad;
    uint id = uint(gi_probe_range.x) + index;
    uint probe = id / GI_PROBE_TEXELS;
    uint start, counts, outputBase;
    vec3 sum = vec3(0.0);
    if (polished) {
        id = uint(gi_probe_range.w) + index - broad;
        uint first = gi_polished_base(tail+1u,count,emission);
        uint texels = gi_polished_before(flags,count)*gi_polished_level(gi_polished_side(flags));
        counts = gi_polished_sky(first,texels,flags);
        outputBase = gi_polished_light(count,emission);
        if ((flags & GI_WEIGHTED_HITS) != 0u) {
            uint offsets = counts + texels/4u + (emission ? texels : 0u);
            sum = weighted_radiance(offsets,texels,id);
        }
        start = first + id*GI_PROBE_PAIRS;
    } else {
        if (probe >= count) return;
        start = base + GI_PROBE_HEADER + (probe+1u)*GI_PROBE_META + id*GI_PROBE_PAIRS;
        counts = gi_probe_counts(base,count);
        outputBase = gi_faces_base();
    }
    if (!polished || (flags & GI_WEIGHTED_HITS) == 0u) {
        for (uint i = 0u; i < GI_PROBE_PAIRS; ++i) {
            uint pair = graph[start+i];
            sum += outgoing(pair & 65535u) + outgoing(pair >> 16u);
        }
    }
    float escapes = 0.0;
    if (graph[base] == 0x324c5052u || graph[base] == GI_PROBE_EMISSION || depth) {
        uint sky = (graph[counts+id/4u] >> ((id%4u)*8u)) & 255u;
        escapes = float(sky);
        sum += gi_probe_sky.rgb * escapes;
        if (emission && !polished) {
            uint colors = depth ? tail+1u+count*GI_DEPTH_WORDS : tail;
            uint texels = count*GI_PROBE_TEXELS;
            uint rgb = graph[colors+id];
            float packedSource = 0.0;
            if (depth) {
                uint field = gi_source_base(gi_probe_tail(base,count)+1u,count,probe);
                vec4 source = gi_source_sample(field+2u*(id%GI_PROBE_LEVEL));
                // Keep the high byte below 127 so the bitcast cannot
                // produce a NaN. Reserve 0 for missing source direction.
                if (source.w > 0.0) {
                    vec4 bytes = vec4(0.5*source.xyz+0.5,(2.0+124.0*source.w)/255.0);
                    packedSource = uintBitsToFloat(packUnorm4x8(bytes));
                }
            }
            light_data[gi_faces_base()+texels+id] = vec4(gi_decode_rgb(uintBitsToFloat(rgb)),packedSource);
        }
    }
    // Keep sky coverage in the existing alpha channel so a rough receiver
    // can replace reflected surfaces without losing any of the visible sky.
    light_data[outputBase+id] = vec4(sum, escapes) / float(2u*GI_PROBE_PAIRS);
}
