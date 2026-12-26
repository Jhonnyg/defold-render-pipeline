#version 430
#include "/drp/features/gi/active.glsl"
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/lighting.glsl"
layout(std430,set=2,binding=7) readonly buffer TransferQuadrature { float samples_data[]; };
layout(std430,set=2,binding=8) buffer TransferLight { vec4 light_data[]; };
layout(std140,set=0,binding=0) uniform GiRebounce {
    vec4 gi_iteration; // Completed gathers, requested gathers, refresh probes.
};
layout(local_size_x=128) in;
#include "/drp/features/gi/source_blocks.glsl"

// Rebuild outgoing radiance from the original live source and the *total*
// indirect incident light gathered so far. The fixed first bounce is
// included in that gather. Adding fixed direct here would count it twice.
void main()
{
    if (gi_reuse != 0u) return;
    uint id = gl_GlobalInvocationID.x;
    vec4 value = vec4(0.0);
    if (id < graph[1]) {
        uint at = transfer_receiver_base() + id;
        vec4 source = light_data[id];
        vec3 albedo = unpackUnorm4x8(uint(source.w)).rgb;
        // The cosine-weighted gather already returns irradiance / pi.
        vec3 reflected = albedo * light_data[at].rgb;
        value.rgb = source.rgb + reflected * samples_data[id*104u+12u];
        // Reuse the receiver slots until the next gather replaces them.
        light_data[at] = value;
        if (gi_iteration.x + 1.0 == gi_iteration.y) {
            // Moving receivers sample outgoing power. Relightable probe
            // texels sample radiance instead, before area weighting.
            light_data[id] = value;
            if (gi_iteration.z > 0.0)
                light_data[gi_outgoing_base()+id].rgb += reflected;
        }
    }
    gi_source_block(value);
}
