uniform sampler2D gi_rough;

// Each grid starts at the center of full-size texel (0,0).
// Reject taps on different surfaces or lobes. Thin features with no
// compatible neighbor use an exact lookup instead of borrowing light.
vec4 gi_reconstruct_rough(vec2 uv, vec3 p, vec3 n, float r)
{
    bool coarse = r >= gi_rough_grid.w;
    float stride = coarse ? 4.0 : 2.0;
    vec2 coord = (uv/gi_screen.yz-0.5)/stride;
    vec2 base = floor(coord);
    vec2 f = fract(coord);
    vec4 sum = vec4(0.0);
    float total = 0.0;
    for (int j=0;j<4;++j) {
        vec2 o = vec2(j&1,j>>1);
        vec2 w = mix(1.0-f,f,o);
        float weight = w.x*w.y;
        if (weight < 1e-4) continue;
        vec2 cell = base+o;
        vec2 tap = (stride*cell+0.5)*gi_screen.yz;
        if (any(greaterThanEqual(tap,vec2(1.0)))) continue;
        vec4 normal = textureLod(gi_normal,tap,0.0);
        float z = textureLod(gi_source,tap,0.0).a;
        if (normal.a < 0.55 || z <= 0.0) continue;
        if (!coarse && gi_rough_grid.z > 0.0) {
            // Invert the quadrant layout in rough.fp. Extra samples
            // were omitted on the coarse side of a material boundary.
            if (normal.a >= gi_rough_grid.w) continue;
            cell = floor(cell*0.5)+mod(cell,2.0)*ceil(0.5*gi_rough_grid.xy);
        }
        vec3 q = gi_view_point(tap,z);
        float tolerance = 0.008 + 2.0*z*gi_screen.z;
        weight *= 1.0-smoothstep(tolerance,2.0*tolerance,abs(dot(q-p,n)));
        weight *= smoothstep(0.92,0.995,dot(n,normalize(normal.rgb*2.0-1.0)));
        weight *= 1.0-smoothstep(0.02,0.10,abs(normal.a-r));
        sum += weight*texelFetch(gi_rough,ivec2(cell),0);
        total += weight;
    }
    vec4 filtered = sum/max(total,1e-6);
    if (total >= 0.16) return filtered;
    // A soft transition avoids a step when coverage changes during a pan.
    return mix(gi_rough_lighting(p,n,r),filtered,smoothstep(0.04,0.16,total));
}
