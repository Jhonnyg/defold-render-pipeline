// Guarded 16x16 faces store mean and mean square of 8 / (8 + hit
// distance). Zero means open sky. Interpolate before computing variance
// so a silhouette also reduces confidence between adjacent texels.
vec2 gi_depth_range(uint start, vec3 point)
{
    vec2 f;
    uint i = start + gi_probe_address(point,16u,f);
    vec2 a = mix(unpackUnorm2x16(graph[i]),unpackUnorm2x16(graph[i+1u]),f.x);
    vec2 b = mix(unpackUnorm2x16(graph[i+18u]),unpackUnorm2x16(graph[i+19u]),f.x);
    vec2 moments = mix(a,b,f.y);
    return vec2(moments.x,max(0.0,moments.y-moments.x*moments.x));
}

float gi_depth_visible(uint start, vec3 point)
{
    vec2 range = gi_depth_range(start,point);
    // One-sided variance bound. A point closer than the mean is visible.
    // Avoid rejecting the originating surface or treating a mixed footprint
    // as a solid blocker.
    float radius = max(0.0,0.96*length(point)-0.02);
    float gap = max(0.0,range.x - 8.0/(8.0+radius));
    float variance = max(range.y,0.00002);
    return variance/(variance+gap*gap);
}

vec3 gi_depth_project(uint start, vec3 offset, vec3 ray, vec3 box, vec3 normal, float roughness, out float confidence, out float hemisphere)
{
    vec2 range = gi_depth_range(start,box);
    vec3 axis = box / max(length(box),1e-6);
    // Project the captured hit onto the receiver ray. Reject solutions
    // behind the receiver and damp corrections near silhouettes.
    float radius = 8.0/max(range.x,1e-5)-8.0;
    float t = radius*dot(axis,ray)-dot(offset,ray);
    float valid = smoothstep(0.0,0.15,t)*smoothstep(0.0,0.04,range.x);
    float consistent = 1.0-smoothstep(0.0025,0.0225,range.y);
    valid *= consistent;
    // Open sky is reliable without a finite hit. A silhouette or a hit
    // behind the receiver cannot support a sharp projected highlight.
    // A hit from the probe can project in front of the receiver and
    // still miss its reflected ray. Compare the lateral miss with the
    // projected angular footprint, including one depth texel of tolerance.
    vec3 miss = axis*radius - offset - t*ray;
    float footprint = max(0.01,radius*(2.0/16.0) + max(t,0.0)*roughness*roughness);
    float alignment = 1.0-smoothstep(1.0,9.0,dot(miss,miss)/max(footprint*footprint,1e-6));
    confidence = mix(1.0,consistent*alignment*smoothstep(0.0,0.15,t),smoothstep(0.0,0.04,range.x));
    // A finite hit below the receiver's tangent plane cannot send
    // radiance to its front face. Fade across the depth footprint.
    float height = dot(normal,axis*radius-offset);
    float above = smoothstep(-footprint,footprint,height);
    // Only clip grazing rays. A face-on reflection can cross the box
    // near the receiver and still have a valid reflection farther away.
    float grazing = 1.0-smoothstep(0.10,0.42,dot(normal,ray));
    hemisphere = mix(1.0,above,grazing*consistent*smoothstep(0.0,0.04,range.x));
    float shift = clamp(t-length(box-offset),-0.8*length(box),length(box));
    return box + ray*(valid*shift);
}

// Each filtered texel may cover more than one emitter. Where their
// directions disagree, blend back to the original probe estimate.
float gi_source_weight(uint depth, vec4 mean, vec3 offset, bool reject)
{
    float agreement = length(mean.xyz);
    if (agreement < 0.5 || mean.w <= 0.0) return 1.0;
    float radius = 8.0/mean.w-8.0;
    vec3 target = mean.xyz*(radius/agreement);
    vec3 delta = target-offset;
    // Change in solid angle for a compact light, bounded at close range.
    float scale = min(1.5,radius*radius/max(dot(delta,delta),1e-5));
    if (reject) scale *= gi_depth_visible(depth,mix(offset,target,0.5));
    return mix(1.0,scale,smoothstep(0.5,0.95,agreement));
}

vec4 gi_source_field(uint source, uint uv, vec2 f)
{
    uint at = source + 2u*uv;
    vec4 a = mix(gi_source_sample(at),gi_source_sample(at+2u),f.x);
    vec4 b = mix(gi_source_sample(at+36u),gi_source_sample(at+38u),f.x);
    return mix(a,b,f.y);
}
