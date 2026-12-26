#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D dof_source;
uniform sampler2D dof_depth;
uniform fs_prefilter { vec4 dof_lens; vec4 dof_grid; vec4 dof_field; };
#include "/drp/features/dof/lens.glsl"

vec4 fieldSum(ivec2 base, ivec2 size)
{
    vec4 sum = vec4(0.0);
    for (int y = 0; y < 2; ++y)
    for (int x = 0; x < 2; ++x)
    {
        ivec2 p = min(base + ivec2(x, y), size - 1);
        float r = dofRadius(texelFetch(dof_depth, p, 0).r);
        vec3 color = texelFetch(dof_source, p, 0).rgb;
        // Keep the entire HDR range. Premultiplication lets bright points
        // cross pixel boundaries without a threshold or a winner-takes-all tap.
        // Keep focused samples available to fill holes under the near field.
        // Their zero far radius excludes them from the background gather.
        float coverage = dofCoverage(-r);
        sum += vec4(color, 1.0) * (dof_field.x < 0.0 ? coverage : 1.0 - coverage);
    }
    return sum;
}

void main()
{
    ivec2 size = textureSize(dof_depth, 0);
    int stride = int(dof_grid.x);
    ivec2 base = dofOrigin(var_texcoord0, size, stride);
    vec4 sum = fieldSum(base, size);
    if (stride == 4)
    {
        sum += fieldSum(base + ivec2(2, 0), size);
        sum += fieldSum(base + ivec2(0, 2), size);
        sum += fieldSum(base + ivec2(2, 2), size);
    }
    out_fragColor = sum * (stride == 4 ? 0.0625 : 0.25);
}
