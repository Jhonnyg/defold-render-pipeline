// DGI4 extends the sparse surface index. Each site has 25 depth words and
// three RGB16 fields per lighting group (direct, indirect and outgoing).
uint gi_tile(uint id) { return graph[31]+1u+43u*id; }
uint gi_direct_base() { return transfer_receiver_base()+graph[1]; }
// The flat anchor packs a one-based patch in the low 16 bits and the
// prebinding flag in bit 16. The top byte holds the rigid slot or skin hint.
const uint GI_ANCHOR_MASK = 0x0000ffffu;
const uint GI_PREBOUND = 0x00010000u;
const uint GI_SKIN_HINT = 255u;
// Runtime scratch only. Pose and receiver settings, then six lobes each for incoming
// bounce, outgoing diffuse and fixed direct. Slots 20 and 21 hold the first
// spotlight. Slots 22..27 modulate indirect occlusion by direction.
const uint GI_ACTOR_SPOT = 20u;
const uint GI_ACTOR_OCCLUSION = 22u;
// Independent, omnidirectional source radiance for direct diffuse lighting.
const uint GI_ACTOR_EMISSION = 28u;
uint gi_actor_base(uint slot) { return gi_direct_base()+graph[1]+slot*29u; }
// Relightable probes append outgoing patch radiance and filtered faces after the last proxy.
uint gi_outgoing_base() { return gi_actor_base(8u); }
uint gi_faces_base() { return gi_outgoing_base() + graph[1]; }
vec3 gi_color(uint at) {
    return vec3(unpackHalf2x16(graph[at]),unpackHalf2x16(graph[at+1u]).x);
}
vec3 gi_mix(uint id, uint field, vec3 gains) {
    uint at=gi_tile(id)+25u+field*2u;
    return gains.x*gi_color(at)+gains.y*gi_color(at+6u)+gains.z*gi_color(at+12u);
}
vec3 gi_axis(uint face) {
    vec3 n=vec3(0);
    n[face/2u]=(face%2u==0u)?1.0:-1.0;
    return n;
}
