#ifndef GI_PROBE_RECEIVER
// The capture and the visible pass share a camera. The trace runs in view
// space and reads positive linear depth, independent of hardware depth range.

#include "/drp/features/gi/trace.glsl"
#include "/drp/features/gi/hit_filter.glsl"

// Keep hits and confidence together. A blurred hole still needs the transfer
// estimate. Treating a miss as a black hit produces very dark silhouettes.
vec4 gi_screen_hit(PBRSurface surface)
{
    vec3 n = surface.normal;
    vec3 ray = reflect(-surface.view,n);
    if (dot(surface.view,n) <= 0.0 || dot(ray,surface.geometricNormal) <= 0.0)
        return vec4(0.0);
    vec2 uv;
    float travel;
    vec3 p = surface.position + surface.geometricNormal*max(0.008,-surface.position.z*gi_screen.z);
    float confidence = gi_trace(p,ray,uv,travel);
    if (confidence <= 0.0) return vec4(0.0);
    return vec4(textureLod(gi_source,uv,0.0).rgb,1.0)*confidence;
}

vec4 gi_resolve(PBRSurface surface, float nv, float r, bool across)
{
    return gi_blur(surface.position,surface.normal,surface.geometricNormal,nv,r,across,24);
}

vec3 gi_screen_reflection(PBRSurface surface, float r, vec3 fallback, vec3 response)
{
    float influence = gi_screen.x == 2.0 ? 1.0-smoothstep(0.24,0.56,r) : 1.0;
    if (influence <= 0.0) return fallback;
    float nv = clamp(dot(surface.view,surface.normal),0.0,1.0);
    vec4 hits = gi_resolve(surface,nv,r,false);
    if (hits.a <= 0.0) return fallback;
    vec3 radiance = hits.rgb / hits.a;
    float confidence = hits.a;
    return mix(fallback,radiance*response,influence*confidence);
}
#endif
