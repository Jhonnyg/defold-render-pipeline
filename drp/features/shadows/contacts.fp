#version 140
#include "/drp/shaders/view_position.glsl"
#include "/drp/shaders/contact_math.glsl"

in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D drp_scene_depth;
uniform sampler2D contact_ao;
uniform fs_shadow_contacts
{
    mat4 contact_inverse;
    mat4 contact_projection;
    vec4 contact_screen; // width, height, active lights, AO available
    vec4 contact_trace;  // max distance, thickness, strength, step count
    // Direction toward the sun (w=0) or local light position and range.
    vec4 contact_light0;
    vec4 contact_light1;
    vec4 contact_light2;
};

// Use the smaller depth difference on each axis. A derivative across
// a silhouette can turn an unlit back face into a false contact.
vec3 contact_axis(vec2 uv, vec2 offset, vec3 p)
{
    float a = textureLod(drp_scene_depth, uv - offset, 0.0).r;
    float b = textureLod(drp_scene_depth, uv + offset, 0.0).r;
    if (a > 0.0 && (b <= 0.0 || abs(a + p.z) < abs(b + p.z)))
        return p - drp_view_position(contact_inverse, uv - offset, a);
    return drp_view_position(contact_inverse, uv + offset, b > 0.0 ? b : -p.z) - p;
}

// Trace a short segment toward one light in view space. A fixed sequence
// keeps still frames stable. Single-layer depth can only confirm nearby
// occlusion. Reject sky, screen exits and unrelated foreground surfaces.
float contact_visibility(vec3 p, vec3 normal, vec4 light, float pixel)
{
    vec3 ray = light.xyz;
    float reach = contact_trace.x;
    if (light.w > 0.0)
    {
        ray -= p;
        float distance = length(ray);
        if (distance >= light.w || distance < pixel) return 1.0;
        reach = min(reach, distance);
    }
    ray = normalize(ray);
    float facing = dot(normal, ray);
    if (facing <= 0.02) return 1.0;
    ray *= reach;
    vec4 origin = contact_projection * vec4(p, 1.0);
    vec4 segment = contact_projection * vec4(ray, 0.0);
    float bias = max(1.25 * pixel, 0.001 * reach);
    float thickness = contact_trace.y;
    if (thickness <= bias || reach < 2.0 * pixel) return 1.0;

    // Cap the march at one pixel per step on its major axis. Solve for
    // the view-space parameter using clip W so near-camera slats cannot
    // fall between taps. Fade at the shorter of the two limits.
    vec2 span = abs((segment.xy - origin.xy * (segment.w / origin.w)) * 0.5 * contact_screen.xy);
    float major = max(span.x, span.y);
    float hit = 0.0;
    for (int i = 1; i <= 16; ++i)
    {
        if (float(i) > contact_trace.w) break;
        float fraction = float(i) / (contact_trace.w + 0.5);
        float t = drp_contact_parameter(origin.w, segment.w, major, fraction, contact_trace.w + 0.5);
        vec4 clip = origin + segment * t;
        if (clip.w <= 0.0 || any(greaterThanEqual(abs(clip.xyz), vec3(clip.w)))) break;
        vec2 uv = clip.xy / clip.w * 0.5 + 0.5;
        float z = textureLod(drp_scene_depth, uv, 0.0).r;
        float delta = -(p.z + ray.z * t) - z;
        if (z <= 0.0 || delta <= bias || delta >= thickness) continue;
        vec2 edge = min(uv, 1.0 - uv) * contact_screen.xy;
        float weight = smoothstep(bias, 2.0 * bias, delta)
            * (1.0 - smoothstep(thickness * 0.65, thickness, delta))
            * (1.0 - smoothstep(0.6, 1.0, fraction))
            * smoothstep(0.0, 6.0, min(edge.x, edge.y));
        hit = max(hit, weight);
    }
    return 1.0 - hit * contact_trace.z * smoothstep(0.02, 0.15, facing);
}

void main()
{
    vec2 uv = var_texcoord0;
    float depth = textureLod(drp_scene_depth, uv, 0.0).r;
    vec4 visibility = vec4(1.0);
    if (contact_screen.w > 0.5)
        visibility.r = textureLod(contact_ao, uv, 0.0).r;
    if (depth > 0.0)
    {
        vec3 p = drp_view_position(contact_inverse, uv, depth);
        float w = abs(contact_projection[3][3]) > 0.5 ? 1.0 : depth;
        float pixel = 2.0 * w / (abs(contact_projection[1][1]) * contact_screen.y);
        vec3 dx = contact_axis(uv, vec2(1.0 / contact_screen.x, 0.0), p);
        vec3 dy = contact_axis(uv, vec2(0.0, 1.0 / contact_screen.y), p);
        vec3 normal = normalize(cross(dx, dy));
        visibility.g = contact_visibility(p, normal, contact_light0, pixel);
        if (contact_screen.z > 1.5) visibility.b = contact_visibility(p, normal, contact_light1, pixel);
        if (contact_screen.z > 2.5) visibility.a = contact_visibility(p, normal, contact_light2, pixel);
    }
    out_fragColor = visibility;
}
