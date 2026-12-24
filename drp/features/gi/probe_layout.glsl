// Probe formats follow the graph and optional packed hit directions.
// Four header words, three 128-entry BRDF tables, then per-probe records.
const uint GI_PROBE_HEADER = 388u;
const uint GI_PROBE_META = 16u;
const uint GI_PROBE_LEVEL = 6u*18u*18u;
const uint GI_PROBE_TEXELS = 3u*GI_PROBE_LEVEL;
const uint GI_PROBE_PAIRS = 32u;
const uint GI_PROBE_EMISSION = 0x334c5052u; // RPL3
const uint GI_PROBE_DEPTH = 0x344c5052u; // RPL4
const uint GI_DEPTH_WORDS = GI_PROBE_LEVEL;
uint gi_probe_counts(uint base, uint count) {
    return base + GI_PROBE_HEADER + count*(GI_PROBE_META + GI_PROBE_TEXELS*GI_PROBE_PAIRS);
}
// RPL3 starts colors here. RPL4 inserts a flags word and radial depth cubes.
uint gi_probe_tail(uint base, uint count) {
    return gi_probe_counts(base,count) + count*GI_PROBE_TEXELS/4u;
}
// RPL6 keeps all RPL4 offsets. Bits 8..15 of the flags word give the
// interior face size of the two additional levels, zero on old bakes.
uint gi_polished_level(uint side) {
    return side == 0u ? 0u : 6u*(side+2u)*(side+2u);
}
// RPL8 uses the high half of flags for one pair of bits per probe.
// Earlier files store both levels on every polished probe.
uint gi_polished_side(uint flags) { return (flags >> 8u) & 255u; }
uint gi_polished_before(uint flags, uint probe) {
    uint mask = flags >> 16u;
    return mask == 0u ? 2u*probe : uint(bitCount(mask & ((1u << (2u*probe))-1u)));
}
uint gi_polished_base(uint depth, uint count, bool emission) {
    return depth + count*(GI_DEPTH_WORDS + (emission ? GI_PROBE_TEXELS+2u*GI_PROBE_LEVEL : 0u));
}
// RPL7 moves the hit lists after the sky counts and optional RGB9E5
// array. Earlier RPL6 probes keep their fixed lists before both arrays.
const uint GI_WEIGHTED_HITS = 2u;
uint gi_polished_sky(uint first, uint texels, uint flags) {
    return first + ((flags & GI_WEIGHTED_HITS) != 0u ? 0u : texels*GI_PROBE_PAIRS);
}
uint gi_polished_light(uint count, bool emission) {
    return gi_glossy() + count*GI_PROBE_TEXELS*(emission ? 2u : 1u);
}
uint gi_probe_base() {
    return graph[3] != 0u ? graph[3]+64u*graph[1] : graph[31]+1u+43u*graph[1];
}

// Project to a cube face with the same basis as the baker. One guard
// texel on all sides evaluates the filter across the adjacent face.
vec2 gi_face_uv(vec3 d, out uint face)
{
    vec3 a = abs(d);
    vec2 uv;
    if (a.x >= max(a.y,a.z)) {
        face = d.x >= 0.0 ? 0u : 1u;
        uv = vec2(d.x >= 0.0 ? -d.z : d.z,d.y) / max(a.x,1e-8);
    } else if (a.y >= a.z) {
        face = d.y >= 0.0 ? 2u : 3u;
        uv = vec2(d.x,d.y >= 0.0 ? -d.z : d.z) / a.y;
    } else {
        face = d.z >= 0.0 ? 4u : 5u;
        uv = vec2(d.z >= 0.0 ? d.x : -d.x,d.y) / a.z;
    }
    return uv;
}

uint gi_probe_address(vec3 d, uint side, out vec2 f)
{
    uint face;
    vec2 uv = gi_face_uv(d,face);
    vec2 p = (uv+1.0)*(0.5*float(side))+0.5;
    f = fract(p);
    uint width = side + 2u;
    return (face*width+uint(p.y))*width+uint(p.x);
}

vec4 gi_source_sample(uint at)
{
    vec4 v = vec4(unpackUnorm2x16(graph[at]),unpackUnorm2x16(graph[at+1u]));
    return vec4(v.xyz*2.0-1.0,v.w);
}

// RPL4 stores this directional source field once per probe, independent
// of roughness. The relight pass copies a compact version into each lobe.
uint gi_source_base(uint depth, uint count, uint probe)
{
    return depth + count*(GI_DEPTH_WORDS+GI_PROBE_TEXELS) + 2u*probe*GI_PROBE_LEVEL;
}

vec4 gi_unpack_source(float bits)
{
    vec4 bytes = unpackUnorm4x8(floatBitsToUint(bits));
    return bits == 0.0 ? vec4(0.0) : vec4(bytes.xyz*2.0-1.0,(bytes.w*255.0-2.0)/124.0);
}
