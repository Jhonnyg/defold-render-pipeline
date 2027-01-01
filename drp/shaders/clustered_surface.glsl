out vec4 out_fragColor;

void main()
{
    PBRMaterial inputs = drp_sample_material(DRP_COVERAGE);
    // Sample normal maps before discard to preserve derivatives at cutout edges.
    PBRSurface surface = pbr_sample_surface(inputs, var_texcoord0);
    if (drp_should_discard(inputs))
    {
        discard;
    }
#ifndef EDITOR
#ifdef DRP_SHADOWS
    if (cluster_debug.z > 0.5)
    {
        out_fragColor = vec4(drp_shadow_cascade_debug(surface), pbr_get_alpha(inputs));
        return;
    }
#endif
    if (cluster_debug.x > 0.5)
    {
        out_fragColor = drp_cluster_debug_color(surface.position);
        return;
    }
#endif
    PBRLighting lighting = pbr_create_lighting();
    if (!inputs.unlit)
    {
        MaterialInfo material = pbr_create_material_info(inputs);
#ifdef EDITOR
        lighting.direct = pbr_evaluate_direct_lighting(material, surface, var_view);
#else
        lighting.direct = drp_evaluate_clustered_lighting(material, surface);
#endif
        lighting.indirect = pbr_evaluate_ambient_lighting(material, ambient_light());
    }
    float visibility = inputs.occlusion;
#ifndef DRP_BLENDED
    visibility *= drp_ambient_visibility(surface.position);
#endif
    vec3 color = pbr_compose_lighting(inputs, lighting, visibility, visibility);
    out_fragColor = vec4(drp_output(color), pbr_get_alpha(inputs));
}
