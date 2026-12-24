#ifndef GI_PROBE_RECEIVER
#ifndef GI_CAPTURE_DEPTH
uniform sampler2D gi_source;
float gi_view_depth_at(vec2 uv) { return textureLod(gi_source,uv,0.0).a; }
#endif
// YZ give the full-resolution pixel size and W the camera near plane.
// In the half-resolution passes, X selects HDR (negative), LDR (zero)
// or the diagnostic display gain (positive). The older path uses pass IDs.
uniform GiScreen { vec4 gi_screen; };
vec2 gi_project(vec3 p)
{
    vec4 clip = drp_ao_projection * vec4(p,1.0);
    return 0.5 + 0.5 * clip.xy / max(clip.w,1e-5);
}

float gi_border(vec2 uv)
{
    vec2 side = min(uv, 1.0-uv);
    return min(side.x,side.y);
}

#ifdef GI_SSR_BACKGROUND
uniform sampler2D gi_background;
vec4 gi_behind(vec2 uv)
{
    ivec2 size = textureSize(gi_background,0);
    return texelFetch(gi_background,clamp(ivec2(uv*vec2(size)),ivec2(0),size-1),0);
}
#endif

float gi_trace_depth(vec2 uv, bool background)
{
#ifdef GI_SSR_BACKGROUND
    if (background) return gi_behind(uv).a;
#endif
    return gi_view_depth_at(uv);
}

// Refine a front-to-back crossing. A ray that goes behind the foreground at
// a silhouette without meeting its surface must fall back, not color the floor.
float gi_trace_layer(vec3 p, vec3 ray, out vec2 uv, out float travel, bool background)
{
    float previous = 0.0;
    float stride = max(0.018, -p.z * gi_screen.z * 1.8);
    travel = stride;
    for (int i=0; i<52; ++i) {
        vec3 q = p + travel*ray;
        if (q.z >= -gi_screen.w) break;
        uv = gi_project(q);
        if (gi_border(uv) <= 0.0) break;
        float z = gi_trace_depth(uv,background);
        if (z > 0.0 && -q.z >= z) {
            for (int j=0; j<7; ++j) {
                float middle = 0.5*(previous + travel);
                vec3 test = p + middle*ray;
                float depth = gi_trace_depth(gi_project(test),background);
                if (depth > 0.0 && -test.z >= depth) travel = middle;
                else previous = middle;
            }
            q = p + travel*ray;
            uv = gi_project(q);
            float gap = -q.z - gi_trace_depth(uv,background);
            float tolerance = 0.025 + 3.0*abs(q.z)*gi_screen.z;
            float confidence = 1.0 - smoothstep(tolerance, 3.0*tolerance, gap);
            return confidence * smoothstep(0.0,0.055,gi_border(uv)) * smoothstep(0.025,0.08,travel);
        }
        previous = travel;
        stride *= 1.105;
        travel += stride;
    }
    uv = vec2(-1.0);
    return 0.0;
}

float gi_trace(vec3 p, vec3 ray, out vec2 uv, out float travel)
{
    return gi_trace_layer(p,ray,uv,travel,false);
}
#endif
