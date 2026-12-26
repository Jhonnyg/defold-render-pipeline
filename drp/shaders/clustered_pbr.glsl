#ifndef DRP_CLUSTERED_PBR_GLSL
#define DRP_CLUSTERED_PBR_GLSL

// The root shader includes the engine's glTF sampling and lighting modules.
// DRP changes punctual-light selection; material decoding, BRDF,
// ambient lighting and composition remain engine-owned.
#include "/drp/shaders/clustered_common.glsl"

#include "/drp/shaders/cluster_lights.glsl"
#define DRP_HAS_CLUSTERED_LIGHTS 1

// Returns true for directional lights so custom shaders can apply sun shadows.
bool drp_sample_cluster_light(uint id, vec3 position, mat4 view_matrix,
    out vec3 direction, out vec3 radiance)
{
    if (id < uint(DRP_CLUSTER_LIGHT_CAPACITY))
    {
        sample_light(int(id), position, view_matrix, direction, radiance);
        return int(lights[id].params.x) == LIGHT_DIRECTIONAL;
    }
    DrpLocalLight lamp = drp_read_light(id);
    vec3 delta = world_to_view_point(lamp.position_range.xyz, view_matrix) - position;
    float attenuation = clamp(1.0 - length(delta) / max(LIGHT_EPSILON, lamp.position_range.w), 0.0, 1.0);
    attenuation *= attenuation;
    direction = light_normalize(delta);
    if (lamp.direction_angle.w > 0.0)
    {
        float outer = cos(lamp.direction_angle.w);
        float inner = max(lamp.radiance_inner.w, outer + LIGHT_EPSILON);
        vec3 axis = world_to_view_dir(lamp.direction_angle.xyz, view_matrix);
        attenuation *= smoothstep(outer, inner, dot(-direction, axis));
    }
    radiance = lamp.radiance_inner.rgb * attenuation;
    return false;
}

PBRLightContribution drp_evaluate_clustered_lighting(MaterialInfo material, PBRSurface surface)
{
    PBRLightContribution total = pbr_create_light_contribution();
#ifdef DRP_SURFACE_GI
    int sun = gi_sun();
    int spot = gi_spot();
#endif
    uvec2 entry = cluster_metadata[drp_cluster_index(surface.position)];
    for (uint index = 0u; index < entry.y; ++index)
    {
        uint light_index = cluster_light_indices[entry.x + index];
        PBRLightSample light;
        drp_sample_cluster_light(light_index, surface.position, var_view, light.direction, light.radiance);
#ifdef DRP_SURFACE_GI
        if (int(light_index) == spot)
            light.radiance *= gi_spot_visibility(var_world.xyz, transpose(mat3(var_view))*var_normal, spot);
        if (int(light_index) == sun)
            light.radiance *= gi_visibility(var_world.xyz, transpose(mat3(var_view))*var_normal, sun);
#endif
        pbr_add_light_contribution(total, pbr_evaluate_light(material, surface, light));
    }
    return total;
}

#endif
