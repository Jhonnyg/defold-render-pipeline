// selection[0] counts live links, selection[1] requests a full gather.
// Group ranges are followed by dirty flags, packed row IDs and the history
// of each bounce. Keep these offsets in sync with selection.lua.
layout(std430,set=2,binding=13) buffer GiSelection { uint selection[]; };

uint range_offset(uint group) { return 2u + 2u * group; }
uint dirty_offset() { return range_offset(graph[2]); }
uint reverse_offset() { return dirty_offset() + graph[1]; }
uint history_offset(uint step, uint id, bool exact)
{
    uint first = reverse_offset() + (selection[0]+1u)/2u;
    return first + (step * (graph[1]+graph[2]) + id) * (exact ? 3u : 2u);
}

// Keep the full exponent and twelve fraction bits per channel. This retains
// the range of HDR lighting, including very small later bounces. The zero
// threshold path keeps the original bits for exact comparisons.
vec3 previous_rgb(uint at, bool exact)
{
    uint a = selection[at], b = selection[at+1u];
    if (exact) return uintBitsToFloat(uvec3(a, b, selection[at+2u]));
    return uintBitsToFloat(uvec3(a, (a>>21u) | (b<<11u), b>>10u) << 11u);
}

void save_rgb(uint at, vec3 rgb, bool exact)
{
    uvec3 word = floatBitsToUint(rgb);
    if (exact) {
        selection[at] = word.x;
        selection[at+1u] = word.y;
        selection[at+2u] = word.z;
    } else {
        word = (word + 1024u) >> 11u;
        selection[at] = word.x | (word.y<<21u);
        selection[at+1u] = (word.y>>11u) | (word.z<<10u);
    }
}

// update.cp reserves the high bit of the saved light count for this frame.
bool incremental() { return (gi_ids[graph[1]] & 0x80000000u) != 0u; }

// Above an eighth of the groups the cost of marking rows can exceed
// gathering every row. Keep this in sync with selection.lua.
uint scatter_limit() { return min(graph[1], (graph[2]+7u)/8u); }
