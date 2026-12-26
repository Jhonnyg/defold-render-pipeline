// The conventional model predicate doesn't contribute to the cluster depth pass.
PBRLightContribution drp_evaluate_clustered_lighting(MaterialInfo material, PBRSurface surface)
{
    PBRLightContribution total = pbr_create_light_contribution();
    int sun = gi_sun();
    int spot = gi_spot();
    int count = light_count();
    for (int i=0; i<count; ++i) {
        PBRLightSample light;
        sample_light(i,surface.position,var_view,light.direction,light.radiance);
        if (i==spot) light.radiance *= gi_spot_visibility(var_world.xyz,transpose(mat3(var_view))*var_normal,i);
        if (i==sun) light.radiance *= gi_visibility(var_world.xyz,transpose(mat3(var_view))*var_normal,i);
        pbr_add_light_contribution(total,pbr_evaluate_light(material,surface,light));
    }
    return total;
}
