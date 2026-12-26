#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D dof_source;
uniform sampler2D dof_depth;
uniform sampler2D dof_near;
uniform sampler2D dof_far;
uniform fs_composite { vec4 dof_lens; };
#include "/drp/features/dof/lens.glsl"

void main()
{
    vec2 uv = var_texcoord0;
    vec2 halfUV = uv * vec2(textureSize(dof_depth, 0)) / (2.0 * vec2(textureSize(dof_near, 0)));
    float radius = dofRadius(texture(dof_depth, uv).r);
    vec3 sharp = texture(dof_source, uv).rgb;
    vec4 foreground = texture(dof_near, halfUV);
    vec4 background = texture(dof_far, halfUV);
    // Evaluate focus at the original depth to keep sharp silhouettes sharp.
    vec3 farColor = background.rgb / max(background.a, 0.00001);
    vec3 base = mix(sharp, farColor, dofCoverage(radius) * smoothstep(0.0, 0.05, background.a));
    // At a blurred silhouette, fill the covered side with adjacent background
    // where available. Hidden geometry cannot be reconstructed from one layer.
    float cover = dofCoverage(-radius);
    vec3 nearColor = foreground.rgb / max(foreground.a, 0.00001);
    vec3 fill = mix(nearColor, farColor, smoothstep(0.0, 0.4, background.a));
    base = mix(base, fill, cover);
    out_fragColor = vec4(foreground.rgb + base * (1.0 - foreground.a), 1.0);
}
