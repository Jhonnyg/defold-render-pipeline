#ifndef EDITOR
#include "/drp/features/gi/surface.glsl"
#include "/drp/features/gi/dynamic.glsl"
#endif
void main()
{
    PBRMaterial inputs = drp_sample_material(GI_ALPHA);
    PBRSurface surface = pbr_sample_surface(inputs, var_texcoord0);
    if (drp_should_discard(inputs)) discard;
#if !defined(EDITOR) && !defined(GI_MODEL)
    if (cluster_debug.x > 0.5) {
        out_fragColor = drp_cluster_debug_color(surface.position);
        return;
    }
#endif
    float visibility = inputs.occlusion * drp_ambient_visibility(surface.position);
    PBRLighting lighting = pbr_create_lighting();
    vec3 bounce = vec3(0.0);
    bool reconstructed = false;
    if (!inputs.unlit) {
        MaterialInfo material = pbr_create_material_info(inputs);
        lighting.indirect = pbr_evaluate_ambient_lighting(material,ambient_light());
#ifdef EDITOR
        lighting.direct = pbr_evaluate_direct_lighting(material,surface,var_view);
#else
        lighting.direct = drp_evaluate_clustered_lighting(material,surface);
        // Cosine-weighted gather already accounts for the receiving Lambertian 1/pi.
        vec3 incoming = var_gi.rgb, fixedLight=var_fixed.rgb;
        vec3 worldN=normalize(transpose(mat3(var_view))*var_normal);
        uint anchor = var_gi_anchor & GI_ANCHOR_MASK;
#ifdef GI_ADAPTIVE
        // Interpolate across mixed triangles. Keep the patch lookup until
        // the vertex result is fully supported, including on shared edges.
        if (gi_settings.z > 0.5 && var_fixed.w < 0.999) {
            reconstructed = gi_surface(var_world,worldN,incoming,fixedLight,anchor);
            incoming = mix(incoming, var_gi.rgb, var_fixed.w);
            fixedLight = mix(fixedLight, var_fixed.rgb, var_fixed.w);
        }
#else
        if (gi_settings.z > 0.5)
            reconstructed = gi_surface(var_world,worldN,incoming,fixedLight,anchor);
#endif
        if (gi_motion.x > 0.0)
            gi_dynamic(var_world,worldN,incoming,fixedLight,anchor);
        lighting.direct.diffuse += material.diffuseColor*fixedLight;
        bounce = material.diffuseColor * incoming * gi_settings.x;
        lighting.indirect.diffuse += bounce;
#endif
    }
    vec3 color = pbr_compose_lighting(inputs,lighting,visibility,visibility);
#ifndef EDITOR
    if (gi_settings.y == 1.0) color = bounce * visibility;
    if (gi_settings.y == 2.0) color = mix(vec3(1,0,0.25),vec3(0.02,0.7,0.35),var_gi.a);
    if (gi_settings.y == 3.0) {
        color = reconstructed ? vec3(0,1,0) : (var_gi.a > 0.999 ? vec3(0,0,1) : vec3(1,0,0));
#ifdef GI_ADAPTIVE
        if (var_fixed.w >= 0.999) color = vec3(1,1,0);
#endif
    }
#endif
    out_fragColor = vec4(drp_output(color),pbr_get_alpha(inputs));
}
