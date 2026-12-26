#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D dof_source;
uniform sampler2D dof_depth;
uniform sampler2D dof_near;
uniform sampler2D dof_far;
uniform fs_composite { vec4 dof_lens; vec4 dof_grid; };
#include "/drp/features/dof/lens.glsl"

void main()
{
    vec2 uv = var_texcoord0;
    vec2 layerUV = uv * vec2(textureSize(dof_depth, 0)) / (dof_grid.x * vec2(textureSize(dof_far, 0)));
    float radius = dofRadius(texture(dof_depth, uv).r);
    vec3 sharp = texture(dof_source, uv).rgb;
    vec4 foreground = dof_lens.z < 0.0 ? texture(dof_near, layerUV) : vec4(0.0);
    vec4 background = texture(dof_far, layerUV);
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
