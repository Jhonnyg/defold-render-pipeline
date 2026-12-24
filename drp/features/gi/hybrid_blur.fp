#version 430
#include "/drp/features/gi/hybrid.glsl"
#include "/drp/features/gi/trace.glsl"
#include "/drp/features/gi/hit_filter.glsl"

uniform GiTraceScale { vec4 gi_trace_scale; };

// Feather the hit-to-probe boundary without blurring the reflected color.
// Premultiplied radiance and confidence must fade together.
float gi_support(vec2 uv, vec2 d)
{
    return textureLod(gi_hits,uv+vec2(d.x,0),0.0).a
         + textureLod(gi_hits,uv-vec2(d.x,0),0.0).a
         + textureLod(gi_hits,uv+vec2(0,d.y),0.0).a
         + textureLod(gi_hits,uv-vec2(0,d.y),0.0).a;
}

void main()
{
    out_fragColor = vec4(0.0);
    vec2 uv = var_texcoord0;
    vec4 normal = textureLod(gi_normal,uv,0.0);
    float r = gi_trace_scale.x*normal.a;
    if (gi_polish(r) <= 0.0) return;
    float z = textureLod(gi_source,uv,0.0).a;
    if (z <= 0.0) return;
    vec3 n = normalize(normal.rgb*2.0-1.0);
    vec3 p = gi_view_point(uv,z);
    float nv = clamp(dot(n,normalize(-p)),0.0,1.0);
    out_fragColor = gi_blur(p,n,n,nv,r,true,12);
    if (gi_trace_scale.z > 0.5 && out_fragColor.a > 0.0) {
        vec2 d = 1.0 / vec2(textureSize(gi_hits,0));
        float coverage = (gi_support(uv,1.5*d)+gi_support(uv,3.5*d))*0.125;
        out_fragColor *= smoothstep(0.45,1.0,coverage);
    }
}
