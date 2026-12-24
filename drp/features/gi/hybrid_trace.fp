#version 430
#include "/drp/features/gi/hybrid.glsl"
#define GI_SSR_BACKGROUND
#include "/drp/features/gi/trace.glsl"
uniform sampler2D gi_radiance;

uniform GiTraceScale { vec4 gi_trace_scale; };

void main()
{
    // Use the center of the chosen full-resolution texel for both
    // inputs, including odd window sizes. Clear misses have zero confidence.
    out_fragColor = vec4(0.0);
    vec2 uv = (floor(var_texcoord0/gi_screen.yz)+0.5)*gi_screen.yz;
    vec4 normal = textureLod(gi_normal,uv,0.0);
    float r = gi_trace_scale.x*normal.a;
    if (gi_polish(r) <= 0.0) return;
    float z = textureLod(gi_source,uv,0.0).a;
    if (z <= 0.0) return;
    vec3 n = normalize(normal.rgb*2.0-1.0);
    vec3 p = gi_view_point(uv,z);
    vec3 v = normalize(-p);
    if (dot(n,v) <= 0.0) return;
    vec2 hit;
    float travel;
    vec3 origin = p+n*max(0.008,z*gi_screen.z);
    vec3 ray = reflect(-v,n);
    float weight = gi_trace(origin,ray,hit,travel);
    if (weight > 0.0)
        out_fragColor = vec4(gi_unpack_hdr(textureLod(gi_radiance,hit,0.0)),1.0)*weight;

    // A crossing rejected behind a foreground silhouette may still see the
    // static room. Keep valid actor hits and never retry off-screen rays.
    if (gi_trace_scale.y < 0.5 || weight >= 1.0 || hit.x < 0.0) return;
    float front = gi_trace_depth(hit,false);
    float back = gi_trace_depth(hit,true);
    if (front <= 0.0 || back <= front+max(0.04,0.02*front)) return;
    vec2 other;
    float distanceAlongRay;
    float support = gi_trace_layer(origin,ray,other,distanceAlongRay,true);
    if (support > 0.0)
        out_fragColor += vec4(gi_behind(other).rgb,1.0)*((1.0-weight)*support);
}
