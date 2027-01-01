#ifndef DRP_SHADOWS_GLSL
#define DRP_SHADOWS_GLSL

#include "/drp/shaders/shadow_math.glsl"
#ifndef DRP_BLENDED
#include "/drp/shaders/ambient_occlusion.glsl"
#endif

uniform sampler2D drp_shadow_local;
uniform sampler2D drp_shadow_directional;

// The cluster list prefix holds a lookup indexed by the current compact
// light ID, including DRP lights. Zero denotes a missing map. Other entries
// are absolute word addresses in the same buffer, encoded as floats.
uint drp_shadow_header(uint id)
{
    if (cluster_debug.y < 1.0) return 0u;
    return uint(uintBitsToFloat(cluster_light_indices[uint(cluster_debug.y) - 1u + id]));
}

struct DrpShadowReceiver
{
    ivec2 origin;
    int side;
    vec2 center;
    vec2 gradient;
    vec2 planes;
    float depth;
    float bias;
};

// Return positive linear blocker depth or zero for an unblocked tap.
// Clamping happens in tile pixels, so even the widest search cannot read
// another light's map. No screen derivatives inside the clustered loop.
float drp_shadow_blocker(DrpShadowReceiver r, bool directional, ivec2 pixel)
{
    pixel = clamp(pixel, ivec2(0), ivec2(r.side - 1));
    float z;
    if (directional) z = texelFetch(drp_shadow_directional, r.origin + pixel, 0).r;
    else z = texelFetch(drp_shadow_local, r.origin + pixel, 0).r;
    float delta = dot(r.gradient, vec2(pixel) + 0.5 - r.center);
    float receiver = drp_shadow_plane_depth(directional, r.depth, delta);
    float blocker = mix(r.planes.x, r.planes.y, z);
    // Separate selects avoid a short-circuit branch on every texture read.
    float hit = blocker < receiver - r.bias ? blocker : 0.0;
    return z < 1.0 ? hit : 0.0;
}

// A 3x3 footprint keeps point taps inside the overlapping face guard.
float drp_shadow_pcf(DrpShadowReceiver r, bool directional)
{
    vec3 wx = drp_shadow_weights(fract(r.center.x));
    vec3 wy = drp_shadow_weights(fract(r.center.y));
    ivec2 start = ivec2(floor(r.center)) - 1;
    float visibility = 0.0;
    for (int j = 0; j < 3; ++j)
        for (int i = 0; i < 3; ++i)
            if (drp_shadow_blocker(r, directional, start + ivec2(i,j)) == 0.0)
                visibility += wx[i] * wy[j];
    return visibility;
}

// Opposite samples are independent reads. Return the sum of blocker
// depths and the number of hits for the pair.
vec2 drp_shadow_pair(DrpShadowReceiver r, bool directional, vec2 offset)
{
    float a = drp_shadow_blocker(r, directional, ivec2(floor(r.center + offset)));
    float b = drp_shadow_blocker(r, directional, ivec2(floor(r.center - offset)));
    return vec2(a + b, sign(a) + sign(b));
}

float drp_shadow_pcss(DrpShadowReceiver r, bool directional, float source,
                      float texel, float limit, bool high)
{
    // Always check the nearest texel plus its bilinear neighbors. Reuse
    // these comparisons at contact, where a broad search can miss thin edges.
    vec2 p = r.center - 0.5;
    ivec2 start = ivec2(floor(p));
    vec4 depths = vec4(drp_shadow_blocker(r, directional, start),
                       drp_shadow_blocker(r, directional, start + ivec2(1,0)),
                       drp_shadow_blocker(r, directional, start + ivec2(0,1)),
                       drp_shadow_blocker(r, directional, start + ivec2(1,1)));
    vec4 hits = sign(depths);
    vec2 rows = mix(hits.xz, hits.yw, fract(p.x));
    float contact = 1.0 - mix(rows.x, rows.y, fract(p.y));
    if (source <= 0.0 || limit <= 0.5) return contact;

    // A sun's light-space origin is arbitrary. Search its full bounded
    // footprint, independent of caster padding. The spot near plane gives
    // an upper bound on the projected local source footprint.
    float search = directional ? limit :
        drp_shadow_radius(false, source, r.depth, r.planes.x, texel, limit);
    if (search <= 0.5) return contact;
    float blockers = dot(hits, vec4(1.0));
    float sum = dot(depths, vec4(1.0));
    // Cover the search boundary in every direction. A sparse spiral here
    // can miss blockers near the outer edge of a wide penumbra, resulting
    // in a sudden jump to full light. Also probe midway to the center.
    // Six outer and two half-radius probes, or eight and four on High.
    vec2 acc = drp_shadow_pair(r, directional, vec2(search, 0.0));
    vec2 middle = vec2(0.35355339 * search);
    acc += drp_shadow_pair(r, directional, middle);
    if (high)
    {
        acc += drp_shadow_pair(r, directional, vec2(0.0, search));
        acc += drp_shadow_pair(r, directional, middle * 2.0);
        acc += drp_shadow_pair(r, directional, middle * vec2(-2.0, 2.0));
        acc += drp_shadow_pair(r, directional, middle * vec2(-1.0, 1.0));
    }
    else
    {
        acc += drp_shadow_pair(r, directional, search * vec2( 0.5, 0.86602540));
        acc += drp_shadow_pair(r, directional, search * vec2(-0.5, 0.86602540));
    }
    sum += acc.x;
    blockers += acc.y;
    if (blockers == 0.0) return 1.0;
    float radius = drp_shadow_radius(directional, source, r.depth, sum / blockers, texel, limit);
    if (radius <= 0.5) return contact;

    // Advance four golden-angle spokes together. Each group issues four
    // independent reads, preserving the 16/32 tap disk and radial spacing.
    const mat2 filter_turn = mat2(-0.73736888, 0.67549029, -0.67549029, -0.73736888);
    int taps = high ? 32 : 16;
    float visibility = 0.0;
    vec2 axis0 = vec2(1.0, 0.0);
    vec2 axis1 = filter_turn * axis0;
    vec2 axis2 = filter_turn * axis1;
    vec2 axis3 = filter_turn * axis2;
    const mat2 step4 = filter_turn * filter_turn * filter_turn * filter_turn;
    for (int i = 0; i < taps; i += 4)
    {
        vec4 distances = radius * sqrt((float(i) + vec4(0.5, 1.5, 2.5, 3.5)) / float(taps));
        vec4 blockers4 = vec4(
            drp_shadow_blocker(r, directional, ivec2(floor(r.center + axis0 * distances.x))),
            drp_shadow_blocker(r, directional, ivec2(floor(r.center + axis1 * distances.y))),
            drp_shadow_blocker(r, directional, ivec2(floor(r.center + axis2 * distances.z))),
            drp_shadow_blocker(r, directional, ivec2(floor(r.center + axis3 * distances.w))));
        visibility += dot(vec4(equal(blockers4, vec4(0.0))), vec4(1.0));
        axis0 = step4 * axis0;
        axis1 = step4 * axis1;
        axis2 = step4 * axis2;
        axis3 = step4 * axis3;
    }
    return mix(contact, visibility / float(taps), smoothstep(0.5, 1.5, radius));
}

// Each view is a column-major world-to-clip matrix, tile UV transform,
// then near, far and world units per texel (at unit depth for local lights).
// Use a constant for each light path so a tap needs only its own atlas and
// depth equation, even when both light types occur in a cluster.
float drp_shadow_view(bool directional, uint view, PBRSurface surface, vec4 light, vec4 settings, float limit)
{
    mat4 projection = mat4(drp_read_light_vector(view), drp_read_light_vector(view + 4u),
                           drp_read_light_vector(view + 8u), drp_read_light_vector(view + 12u));
    vec4 tile = drp_read_light_vector(view + 16u);
    vec4 scale = drp_read_light_vector(view + 20u);
    vec4 clip = projection * vec4(surface.worldPosition, 1.0);
    if (clip.w <= 0.0) return 1.0;

    DrpShadowReceiver r;
    r.planes = scale.xy;
    r.origin = ivec2(round(tile.xy / tile.w));
    r.side = int(round(tile.z / tile.w));
    float texel = scale.z * clip.w;

    // Reconstruct the geometric normal and viewing ray in light space.
    // The local ray is parameterized by axial depth, not radial distance.
    vec4 n = projection * vec4(surface.worldGeometricNormal, 0.0);
    float half_span = 0.5 * scale.z * float(r.side);
    vec2 nxy = n.xy * half_span;
    vec2 ray = directional ? vec2(0.0) : clip.xy * (half_span / clip.w);
    float facing = directional ? n.z * 0.5 * (scale.y - scale.x) : n.w + dot(nxy, ray);
    float cosine = clamp(abs(facing) * inversesqrt(1.0 + dot(ray, ray)), 0.0, 1.0);
    float grazing = sqrt(max(1.0 - cosine * cosine, 0.0));
    clip -= n * (sign(facing) * settings.y * texel * grazing);
    if (clip.w <= 0.0 || any(greaterThan(abs(clip.xyz), vec3(clip.w)))) return 1.0;

    // Bound the gradient at grazing angles. Bias is measured in world
    // texels, independent of the nonlinear depth buffer and sun padding.
    vec2 slope = -nxy * sign(facing) / max(abs(facing), 0.15);
    r.center = (clip.xy / clip.w * 0.5 + 0.5) * float(r.side);
    r.depth = directional ? mix(scale.x, scale.y, clip.z * 0.5 + 0.5) : clip.w;
    r.gradient = slope * texel;
    r.bias = drp_shadow_depth_bias(texel, settings.x, length(slope));
    if (settings.w < 1.5)
        return drp_shadow_blocker(r, directional, ivec2(floor(r.center))) > 0.0 ? 0.0 : 1.0;
    if (settings.w < 2.5)
        return drp_shadow_pcf(r, directional);
    return drp_shadow_pcss(r, directional, light.w, texel, limit, settings.w > 3.5);
}

const uint DRP_SHADOW_VIEW_WORDS = 24u;
float drp_shadow_map_visibility(uint header, vec4 light, PBRSurface surface)
{
    vec4 settings = drp_read_light_vector(header + 4u); // depth and normal bias, blend, filter
    vec4 local = drp_read_light_vector(header + 12u); // light position and filter radius cap
    // Views always follow the four header vectors.
    uint first = header + 16u;
    if (light.x > 1.5)
        return drp_shadow_view(false, first, surface, light, settings, local.w);
    if (light.x == 1.0)
    {
        vec3 delta = surface.worldPosition - local.xyz;
        if (settings.w < 2.5)
        {
            uint face = drp_shadow_point_face(delta);
            return drp_shadow_view(false, first + face * DRP_SHADOW_VIEW_WORDS, surface, light, settings, local.w);
        }
        // Every point face has the same perspective scale. Blend final
        // visibility, never raw axial depths from different projections.
        vec3 a = abs(delta);
        float largest = max(a.x, max(a.y, a.z));
        float width = drp_shadow_face_width(largest, drp_read_light_vector(first + 20u).z);
        float total = 0.0, weights = 0.0;
        for (int axis = 0; axis < 3; ++axis)
        {
            float weight = drp_shadow_face_weight(a[axis], largest, width);
            if (weight <= 0.0) continue;
            uint face = uint(2 * axis) + (delta[axis] >= 0.0 ? 0u : 1u);
            total += weight * drp_shadow_view(false, first + face * DRP_SHADOW_VIEW_WORDS, surface, light, settings, local.w);
            weights += weight;
        }
        return total / weights;
    }

    vec4 splits = drp_read_light_vector(header + 8u);
    int count = int(light.z);
    float depth = -surface.position.z;
    int cascade = drp_shadow_cascade(splits, count, depth);
    if (cascade == count) return 1.0;
    uint view = first + uint(cascade) * DRP_SHADOW_VIEW_WORDS;
    float visibility = drp_shadow_view(true, view, surface, light, settings, local.w);
    float start = cascade == 0 ? cluster_z_params.x : splits[cascade - 1];
    float weight = drp_shadow_transition(depth, start, splits[cascade], settings.z);
    if (weight > 0.0)
    {
        float next = cascade + 1 == count ? 1.0 :
            drp_shadow_view(true, view + DRP_SHADOW_VIEW_WORDS, surface, light, settings, local.w);
        visibility = mix(visibility, next, weight);
    }
    return visibility;
}

float drp_shadow_visibility(uint header, PBRSurface surface)
{
    vec4 light = drp_read_light_vector(header); // type, priority rank, view count, source size
    float visibility = drp_shadow_map_visibility(header, light, surface);
#ifndef DRP_BLENDED
    if (light.y <= cluster_debug.w)
    {
        // Match the unjittered depth prepass. R carries filtered AO and
        // GBA carry independent contact visibility for the first three lights.
        vec4 clip = drp_ao_projection * vec4(surface.position, 1.0);
        vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
        vec4 contacts = textureLod(drp_ao_texture, uv, 0.0);
        visibility = min(visibility, contacts[int(light.y)]);
    }
#endif
    return visibility;
}

vec3 drp_shadow_cascade_color(uint light_index, PBRSurface surface)
{
    uint header = drp_shadow_header(light_index);
    if (header == 0u) return vec3(0.0);
    vec4 light = drp_read_light_vector(header);
    if (light.x > 0.5) return vec3(0.0);
    int count = int(light.z);
    int i = drp_shadow_cascade(drp_read_light_vector(header + 8u), count, -surface.position.z);
    if (i == count) return vec3(0.0);
    if (i == 0) return vec3(0.1, 0.9, 0.25);
    if (i == 1) return vec3(0.1, 0.5, 1.0);
    return i == 2 ? vec3(1.0, 0.5, 0.1) : vec3(0.9, 0.1, 0.7);
}

vec3 drp_shadow_cascade_debug(PBRSurface surface)
{
    uvec2 entry = cluster_metadata[drp_cluster_index(surface.position)];
    vec3 color = vec3(0.0);
    for (uint i = 0u; i < entry.y; ++i)
    {
        color = drp_shadow_cascade_color(cluster_light_indices[entry.x + i], surface);
        if (any(greaterThan(color, vec3(0.0)))) break;
    }
    return color;
}
#endif
