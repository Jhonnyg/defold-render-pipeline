#ifndef GI_PROBE_RECEIVER
uniform sampler2D gi_hits;
// Integrate nearby mirror hits in the receiver plane. At grazing angles a
// GGX lobe gets narrower across the incidence plane. Approximate the angular
// footprint with half of the total optical path beyond the reflector.
vec4 gi_blur(vec3 p, vec3 n, vec3 plane, float nv, float r, bool across, int steps)
{
    vec2 uv = gi_project(p);
    vec2 focal = vec2(drp_ao_projection[0][0],drp_ao_projection[1][1]);
    vec2 incidence = n.xy + p.xy/(-p.z)*n.z;
    vec2 tangent = dot(incidence,incidence) < 1e-8 ? vec2(1,0) : normalize(incidence);
    vec2 a = 0.5 * min(r*r,0.14) * focal * tangent;
    vec2 b = 0.5 * min(r*r,0.14) * focal * vec2(-tangent.y,tangent.x) * max(nv,0.15);
    vec2 axis = across ? b : a;
    // The projected GGX marginal is proportional to (1 + x*x)^(-3/2).
    // Closely spaced taps give a smoother silhouette than a sparse 2D spiral.
    vec4 sum = textureLod(gi_hits,uv,0.0);
    float weight = 1.0;
    // A mirror-like material can cover only a few half-resolution texels.
    // Keep the angular support of the GGX kernel but avoid repeatedly
    // sampling the same footprint. Fade in the last pair of taps as the
    // footprint grows so a change of sample count cannot pop.
    float radius = float(steps);
    float spacing = steps == 24 ? 0.125 : 0.18;
    if (steps == 12) {
        vec2 extent = abs(axis)*vec2(textureSize(gi_hits,0));
        radius = clamp(3.0*max(extent.x,extent.y),3.0,12.0);
        spacing *= 12.0/radius;
    }
    int taps = int(ceil(radius));
    for (int k=-taps; k<=taps; ++k) {
        if (k == 0) continue;
        float x = float(k) * spacing;
        vec2 tap = uv + axis*x;
        if (gi_border(tap) <= 0.0) continue;
        float z = textureLod(gi_source,tap,0.0).a;
        vec3 q = z * vec3((2.0*tap-1.0+drp_ao_projection[2].xy)/focal,-1.0);
        float tolerance = 0.008 + 2.0*z*gi_screen.z;
        float offset = abs(dot(q-p,plane));
        float w = 1.0-smoothstep(tolerance,2.0*tolerance,offset);
        if (z <= 0.0 || w <= 0.0) continue;
        float inv = inversesqrt(1.0+x*x);
        w *= inv*inv*inv * min(1.0,radius+1.0-float(abs(k)));
        sum += w*textureLod(gi_hits,tap,0.0);
        weight += w;
    }
    return sum/weight;
}

#endif
