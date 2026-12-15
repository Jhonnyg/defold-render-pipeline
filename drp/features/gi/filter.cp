#version 430
#include "/drp/features/gi/graph.glsl"
layout(std430, set=2, binding=8) buffer TransferLight { vec4 light_data[]; };
layout(local_size_x=64) in;

// Each site is filtered once, after gather. Reuse the now-dead source
// radiance slots. Vertex fallback still reads the original gathers.
void main()
{
    uint id = gl_GlobalInvocationID.x;
    if (id >= graph[1]) return;
    uint row = surface_record(id);
    uint base = transfer_receiver_base();
    vec4 sum = light_data[base+id]*2.0;
    for (uint k=0u;k<8u;++k) {
        uint other = surface_neighbour(row,k);
        if (other >= graph[1]) continue;
        sum += light_data[base+other];
    }
    light_data[id] = vec4(sum.rgb/sum.a,1.0);
}
