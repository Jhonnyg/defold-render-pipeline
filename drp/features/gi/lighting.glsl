// DGI4 extends the sparse surface index. Each site has 25 depth words and
// three RGB16 fields per lighting group (direct, indirect and outgoing).
uint gi_tile(uint id) { return graph[31]+1u+43u*id; }
uint gi_direct_base() { return transfer_receiver_base()+graph[1]; }
vec3 gi_color(uint at) {
    return vec3(unpackHalf2x16(graph[at]),unpackHalf2x16(graph[at+1u]).x);
}
vec3 gi_mix(uint id, uint field, vec3 gains) {
    uint at=gi_tile(id)+25u+field*2u;
    return gains.x*gi_color(at)+gains.y*gi_color(at+6u)+gains.z*gi_color(at+12u);
}
