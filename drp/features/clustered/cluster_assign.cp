#version 430

#include "/drp/shaders/clustered_config.glsl"
#include "/drp/shaders/cluster_geometry.glsl"

// Builds the compact light list consumed by clustered fragment shaders.
// Each cluster tests batches of engine and storage-buffer lights in parallel.

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

uniform ClusterAssignParams
{
    highp mat4 view_matrix;
    highp vec4 cluster_grid;
    highp vec4 cluster_limits;
    highp vec4 cluster_z_params;
};

const uint MAX_LIGHT_COUNT = uint(DRP_CLUSTER_LIGHT_CAPACITY);
const uint MAX_CLUSTER_LIGHTS = uint(DRP_CLUSTER_LIST_CAPACITY);

struct Light
{
    vec4 position;
    vec4 color;
    vec4 direction_range;
    vec4 params;
};

// The engine recognizes this block by name and binds its existing std140 UBO.
// Engine light IDs remain stable. Additional lights start at MAX_LIGHT_COUNT.
layout(std140) uniform LightBuffer
{
    vec4 light_info;
    Light lights[DRP_CLUSTER_LIGHT_CAPACITY];
};

struct ClusterBounds
{
    vec4 minimum;
    vec4 maximum;
};

layout(std430, set = 2, binding = 0) readonly buffer ClusterBoundsBuffer
{
    ClusterBounds cluster_bounds[];
};

layout(std430, set = 2, binding = 1) readonly buffer ClusterDepthRangesBuffer
{
    uvec2 cluster_depth_ranges[];
};

layout(std430, set = 2, binding = 2) buffer ClusterMetadataBuffer
{
    uvec2 cluster_metadata[];
};

layout(std430, set = 2, binding = 4) buffer ClusterCountersBuffer
{
    uint cluster_counters[4];
};

layout(std430, set = 2, binding = 5) buffer ClusterOverflowBuffer
{
    uint cluster_overflow[];
};

#define DRP_CLUSTER_ASSIGN
#include "/drp/shaders/cluster_lights.glsl"

// Scan all resident lights in groups of 64. The shared memory footprint
// depends on the maximum list length, never on the number of scene lights.
shared uint hits[2];
shared float scores[64];
shared uint accepted[DRP_CLUSTER_LIST_CAPACITY];
shared float priorities[DRP_CLUSTER_LIST_CAPACITY];
shared uint count;
shared uint offset;

bool evaluate_candidate(Light light, ClusterBounds bounds, out float score)
{
    uint type = uint(light.params.x + 0.5);
    if (type == 0u)
    {
        // Directional lights affect the whole view and must remain resident
        // when local lights overflow a cluster list.
        score = 3.4028234e38;
        return true;
    }

    vec3 position = (view_matrix * vec4(light.position.xyz, 1.0)).xyz;
    float range = light.direction_range.w;
    bool intersects;
    if (type == 2u)
    {
        vec3 direction = normalize(mat3(view_matrix) * light.direction_range.xyz);
        intersects = cone_aabb(position, direction, range, 0.5 * light.params.w,
            bounds.minimum.xyz, bounds.maximum.xyz);
    }
    else
    {
        intersects = sphere_aabb(position, range,
            bounds.minimum.xyz, bounds.maximum.xyz);
    }
    if (!intersects)
    {
        score = 0.0;
        return false;
    }

    vec3 center = (bounds.minimum.xyz + bounds.maximum.xyz) * 0.5;
    float cluster_radius = length(bounds.maximum.xyz - center);
    vec3 to_center = center - position;
    float center_distance = length(to_center);
    float surface_distance = max(center_distance - cluster_radius, 0.0);
    float attenuation = clamp(
        1.0 - surface_distance / max(range, 0.0001), 0.0, 1.0);
    float cone_weight = 1.0;
    if (type == 2u && center_distance > cluster_radius)
    {
        vec3 direction = normalize(mat3(view_matrix) * light.direction_range.xyz);
        float cone_cos = cos(0.5 * light.params.w);
        float alignment = dot(direction, to_center / center_distance);
        cone_weight = max(clamp(
            (alignment - cone_cos) / max(1.0 - cone_cos, 0.0001),
            0.0, 1.0), 0.05);
    }

    // This is only a residency estimate for overflowing clusters. Actual
    // shading still evaluates the engine's glTF attenuation and BRDF.
    float luminance = dot(max(light.color.rgb, vec3(0.0)),
        vec3(0.2126, 0.7152, 0.0722));
    score = luminance * max(light.params.y, 0.0) *
        attenuation * attenuation * cone_weight;
    return true;
}

Light candidate_light(uint id)
{
    if (id < MAX_LIGHT_COUNT) return lights[id];
    DrpLocalLight local_light = drp_read_light(id);
    Light l;
    l.position = vec4(local_light.position_range.xyz, 1.0);
    l.color = vec4(local_light.radiance_inner.xyz, 1.0);
    l.direction_range = vec4(local_light.direction_angle.xyz, local_light.position_range.w);
    float angle = local_light.direction_angle.w;
    l.params = vec4(angle < 0.0 ? 0.0 : (angle > 0.0 ? 2.0 : 1.0), 1.0, 0.0, 2.0 * angle);
    return l;
}

void main()
{
    uvec3 grid = uvec3(cluster_grid.xyz);
    uint tile = gl_WorkGroupID.x + grid.x * gl_WorkGroupID.y;
    uint cell = tile + grid.x * grid.y * gl_WorkGroupID.z;
    uint lane = gl_LocalInvocationIndex;
    uvec2 span = cluster_depth_ranges[tile];
    ClusterBounds bounds = cluster_bounds[cell];
    if (cluster_limits.w < 0.5 && (span.x == 0xffffffffu ||
        bounds.maximum.w < uintBitsToFloat(span.x) || bounds.minimum.w > uintBitsToFloat(span.y)))
    {
        if (lane == 0u)
        {
            cluster_metadata[cell] = uvec2(0u);
            cluster_overflow[cell] = 0u;
        }
        return;
    }

    uint engine_count = min(uint(light_info.w), MAX_LIGHT_COUNT);
    uint total = engine_count + uint(cluster_limits.z);
    uint limit = min(uint(cluster_limits.x), MAX_CLUSTER_LIGHTS);
    uint candidates = 0u;
    for (uint base = 0u; base < total; base += 64u)
    {
        if (lane < 2u) hits[lane] = 0u;
        barrier();
        uint i = base + lane;
        if (i < total)
        {
            uint id = i < engine_count ? i : (i - engine_count) + MAX_LIGHT_COUNT;
            float score;
            if (evaluate_candidate(candidate_light(id), bounds, score))
            {
                scores[lane] = score;
                atomicOr(hits[lane / 32u], 1u << (lane % 32u));
            }
        }
        barrier();

        // Enumerate only actual hits, in stable ID order. Keep the highest
        // contributions on overflow, including the sun even in dense clusters.
        if (lane == 0u)
        {
            for (uint word = 0u; word < 2u; ++word)
            {
                uint mask = hits[word];
                while (mask != 0u)
                {
                    uint bit = word * 32u + uint(findLSB(mask));
                    mask &= mask - 1u;
                    uint source = base + bit;
                    uint id = source < engine_count ? source : source - engine_count + MAX_LIGHT_COUNT;
                    uint slot = candidates++;
                    if (slot >= limit)
                    {
                        slot = 0u;
                        for (uint j = 1u; j < limit; ++j)
                            if (priorities[j] < priorities[slot] ||
                                (priorities[j] == priorities[slot] && accepted[j] > accepted[slot])) slot = j;
                        if (scores[bit] <= priorities[slot]) continue;
                    }
                    priorities[slot] = scores[bit];
                    accepted[slot] = id;
                }
            }
        }
        barrier();
    }

    if (lane == 0u)
    {
        uint stored = min(candidates, limit);
        uint start = atomicAdd(cluster_counters[0], stored);
        uint capacity = uint(cluster_limits.y);
        count = start < capacity ? min(stored, capacity - start) : 0u;
        // Shadow metadata follows the light records and precedes this frame's lists.
        offset = start + uint(cluster_limits.z) * DRP_LIGHT_WORDS + uint(cluster_z_params.w);
        uint dropped = candidates - count;
        cluster_metadata[cell] = uvec2(offset, count);
        cluster_overflow[cell] = dropped;
        if (dropped != 0u)
        {
            atomicAdd(cluster_counters[1], dropped);
            atomicAdd(cluster_counters[2], 1u);
        }
        atomicMax(cluster_counters[3], candidates);
    }
    barrier();
    for (uint j = lane; j < count; j += gl_WorkGroupSize.x)
        cluster_light_indices[offset + j] = accepted[j];
}
