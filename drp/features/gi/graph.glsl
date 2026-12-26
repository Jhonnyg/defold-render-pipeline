#ifndef DRP_GI_GRAPH
#define DRP_GI_GRAPH
layout(std430, set=2, binding=6) readonly buffer TransferGraph { uint graph[]; };
// In legacy graphs every patch is both a receiver and a source.
// In v2 only the prefix is filtered or referenced by the receiver mesh.
uint gi_receiver_count() { return graph[4]; }
uint transfer_group_base() { return graph[1] + (graph[1] + 127u) / 128u; }
uint transfer_receiver_base() { return transfer_group_base() + graph[2]; }
// The sparse index contains grid constants, bucket offsets, receiver ids and nine words per site.
uint surface_record(uint id) { return graph[28]+6u+graph[29]+graph[1]+9u*id; }
uint surface_neighbour(uint row, uint index) {
    return (graph[row+5u+index/2u] >> (16u*(index%2u))) & 65535u;
}
uint gi_hash(uint xy, uint z) {
    uint key = xy ^ (z * 0x9e3779b9u);
    key = (key ^ (key >> 16u)) * 0x7feb352du;
    key = (key ^ (key >> 15u)) * 0x846ca68bu;
    return key ^ (key >> 16u);
}
#endif
