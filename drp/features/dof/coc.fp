#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D dof_depth;
uniform fs_coc { vec4 dof_lens; };
#include "/drp/features/dof/lens.glsl"

void main()
{
    ivec2 size = textureSize(dof_depth, 0);
    ivec2 base = dofOrigin(var_texcoord0, size);
    vec2 radii = vec2(0.0);
    for (int y = 0; y < 2; ++y)
    for (int x = 0; x < 2; ++x)
    {
        ivec2 p = min(base + ivec2(x, y), size - 1);
        float r = dofRadius(texelFetch(dof_depth, p, 0).r);
        radii = max(radii, vec2(-r, r));
    }
    // Track support separately. A half-covered aperture still has its
    // original radius when interpolated against a texel outside the field.
    out_fragColor = vec4(radii, smoothstep(vec2(0.0), vec2(0.5), radii));
}
