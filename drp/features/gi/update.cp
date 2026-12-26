#version 430
#include "/drp/shaders/clustered_config.glsl"
#define MAX_LIGHT_COUNT DRP_CLUSTER_LIGHT_CAPACITY
#include "/builtins/materials/lighting.glsl"
#include "/drp/features/gi/graph.glsl"
#define GI_ACTIVE_WRITE
#include "/drp/features/gi/active.glsl"

layout(local_size_x=1) in;
layout(std140,set=0,binding=0) uniform GiUpdate {
    vec4 gi_update; // X is the eligible reuse mode, Y permits incremental transfer.
};

// The CPU cannot see Defold's LightBuffer. Keep its active world-space records
// beyond the compaction list and compare them before any transfer dispatch.
// One invocation owns the snapshot. No hashes, readback or one-frame delay.
bool record_changed(uint offset, vec4 value, bool compare)
{
    uvec4 current = floatBitsToUint(value);
    bool changed = false;
    for (uint c = 0u; c < 4u; ++c) {
        if (compare && gi_ids[offset+c] != current[c]) changed = true;
        gi_ids[offset+c] = current[c];
    }
    return changed;
}

void main()
{
    uint offset = graph[1];
    uint count = uint(light_count());
    uint previous = gi_update.x > 0.0 || gi_update.y > 0.0 ? gi_ids[offset] : 0u;
    bool pending = (previous & 0x80000000u) != 0u;
    bool compare = (gi_update.x > 0.0 || gi_update.y > 0.0) && (previous & 0x7fffffffu) == count;
    bool allow = gi_update.y > 0.0 && compare;
    bool changed = gi_update.x == 0.0 || !compare;
    uint start = offset++;
    for (uint i = 0u; i < count; ++i) {
        bool moved = record_changed(offset, lights[i].position, compare);
        if (record_changed(offset+4u,  lights[i].color,           compare)) moved = true;
        if (record_changed(offset+8u,  lights[i].direction_range, compare)) moved = true;
        if (record_changed(offset+12u, lights[i].params,          compare)) moved = true;
        if (moved && int(lights[i].params.x) == LIGHT_DIRECTIONAL) allow = false;
        changed = changed || moved;
        offset += 16u;
    }
    // A stationary frame after motion solves exactly once before whole-frame
    // reuse resumes. Never freeze a below-threshold difference indefinitely.
    gi_ids[start] = count | (allow && changed ? 0x80000000u : 0u);
    gi_reuse = changed || pending ? 0u : uint(gi_update.x);
}
