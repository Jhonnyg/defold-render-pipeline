#include "/drp/shaders/gltf_surface.glsl"
uniform fs_shadow_clip
{
    // x = near, y = reciprocal depth range, in light-view units.
    vec4 drp_shadow_clip;
};
out vec4 out_fragColor;
void main()
{
    PBRMaterial inputs = drp_sample_material(DRP_COVERAGE);
    if (drp_should_discard(inputs)) discard;
    out_fragColor = vec4((-var_position.z - drp_shadow_clip.x) * drp_shadow_clip.y);
}
