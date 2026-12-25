#ifndef EDITOR
#ifndef GI_DIFFUSE_ONLY
#include "/drp/features/gi/reflectance.glsl"
#endif
#include "/drp/features/gi/surface.glsl"
#include "/drp/features/gi/dynamic.glsl"
#include "/drp/features/gi/screen.glsl"
#ifdef GI_HALF_SSR
#include "/drp/features/gi/hybrid_packing.glsl"
#endif
#endif
void main()
{
    PBRMaterial inputs = drp_sample_material(GI_ALPHA);
    PBRSurface surface = pbr_sample_surface(inputs, var_texcoord0);
    if (drp_should_discard(inputs)) discard;
#if !defined(EDITOR) && !defined(GI_PROBE_RECEIVER)
    if (gi_screen.x == -2.0) {
        out_fragColor = gi_screen_hit(surface);
        return;
    }
#endif
#if !defined(EDITOR) && !defined(GI_MODEL)
    if (cluster_debug.x > 0.5) {
        out_fragColor = drp_cluster_debug_color(surface.position);
        return;
    }
#endif
    float visibility = inputs.occlusion * drp_ambient_visibility(surface.position);
    PBRLighting lighting = pbr_create_lighting();
    vec3 bounce = vec3(0.0), reflection = vec3(0.0);
    vec3 broad = vec3(0.0);
    bool reconstructed = false;
#if !defined(GI_DIFFUSE_ONLY) && !defined(EDITOR)
    vec3 response = vec3(0.0);
#endif
#if defined(GI_HALF_SSR) && !defined(EDITOR)
    float roughness = 1.0;
#ifdef GI_DEFER_ROUGH
    bool deferRough = false;
#endif
#endif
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
#ifdef GI_DIFFUSE_ONLY
        const bool upper = false;
#else
        float r = gi_gloss.w > 0.0 ? gi_gloss.w : material.perceptualRoughness;
        if (gi_gloss.w < 0.0) r = mix(GI_SMOOTH,GI_ROUGH,clamp((var_world.z+1.0)*0.25,0.0,1.0));
#ifndef GI_PROBE_RECEIVER
        if (gi_screen.x == -3.0) {
            out_fragColor = gi_resolve(surface,clamp(dot(surface.view,surface.normal),0.0,1.0),r,true);
            return;
        }
#endif
#ifdef GI_HALF_SSR
        roughness = r;
#endif
        bool upper = r >= GI_MID;
        vec3 dielectric = vec3(0.0);
        bool hasReflection = gi_gloss.x > 0.0;
#ifndef GI_PROBE_RECEIVER
        hasReflection = hasReflection || gi_screen.x != 0.0;
#endif
        if (hasReflection) {
            vec2 ab = gi_environment_brdf(dot(surface.view,surface.normal),r);
            response = material.specularWeight * (material.f0*ab.x + material.f90*ab.y);
            // diffuseColor already contains (1 - metallic). Only the
            // dielectric part of the mixed material can scatter diffusely.
            dielectric = material.specularWeight * (material.dielectricF0*ab.x + material.f90*ab.y);
            material.diffuseColor *= 1.0-dielectric;
            lighting.indirect.diffuse *= 1.0-dielectric;
        }
#endif
        uint anchor = var_gi_anchor & GI_ANCHOR_MASK;
        // The planar stencil changes abruptly where a smooth mesh crosses
        // projection axes. Prefer its continuous mesh weights on those faces.
        float vertexWeight = var_curve;
#ifdef GI_ADAPTIVE
        // Interpolate across mixed triangles. Keep the patch lookup until
        // the vertex result is fully supported, including on shared edges.
        vertexWeight = max(vertexWeight,var_fixed.w);
#endif
        if (gi_settings.z > 0.5 && vertexWeight < 0.999) {
            reconstructed = gi_surface(var_world,worldN,incoming,fixedLight,anchor,reflection,broad,upper);
            incoming = mix(incoming, var_gi.rgb, vertexWeight);
            fixedLight = mix(fixedLight, var_fixed.rgb, vertexWeight);
        }
        if (gi_motion.x > 0.0)
            gi_dynamic(var_world,worldN,surface.position,incoming,fixedLight,anchor);
        // The isolated solve muted the fixed groups. Remove the live sun,
        // clustered lights and ambient before adding emitter light once.
        if (gi_settings.y == 6.0) lighting = pbr_create_lighting();
        lighting.direct.diffuse += material.diffuseColor*fixedLight;
#ifndef GI_PROBE_RECEIVER
        // SSR sees this frame's directly lit diffuse surfaces and emitters.
        // Never feed specular or debug colors back into the reflection.
        if (gi_screen.x < 0.0) {
            out_fragColor = vec4(lighting.direct.diffuse + inputs.emissive, -surface.position.z);
            return;
        }
#endif
        bounce = material.diffuseColor * incoming * gi_settings.x;
        lighting.indirect.diffuse += bounce;
#ifndef GI_DIFFUSE_ONLY
        // A probe can shade moving receivers, but its captured scene is static.
        if (gi_gloss.x >= 3.0) {
#ifdef GI_DEFER_ROUGH
            // Keep narrow lobes and partially supported receivers in the
            // original shader. Only broad lobes have zero depth correction.
            deferRough = r >= 0.56 && var_gi.a >= 0.99999;
            if (deferRough) {
                reflection = incoming;
                lighting.indirect.specular = vec3(0.0);
            } else
#endif
            {
                reflection = gi_probe_reflection(var_world,surface.worldNormal,surface.worldView,r,gi_gloss,incoming);
#if defined(GI_HALF_SSR) && !defined(GI_PROBE_HALF)
                // Resolve polished pixels after blending unshaded radiance.
                if (r < 0.5) lighting.indirect.specular = vec3(0.0);
                else
#endif
                {
                    reflection *= response;
                    lighting.indirect.specular = reflection;
                }
            }
        }
#ifndef GI_PROBE_RECEIVER
        else if (gi_gloss.x == 1.0 && var_gi.a >= 0.999) {
            // Narrow or curved parts can miss the planar stencil. Use the
            // original vertex bindings there and across adaptive triangles.
            vec3 vertexLow = upper ? var_mid : var_gloss;
            vec3 vertexHigh = upper ? var_broad : var_mid;
            if (gi_gloss.z > 0.5 && var_curve > 0.0) {
                if (gi_gloss.z < 1.5) {
                    vertexLow = gi_correct(vertexLow,upper ? gi_curve1 : gi_curve0,surface.worldNormal);
                    vertexHigh = gi_correct(vertexHigh,upper ? gi_curve2 : gi_curve1,surface.worldNormal);
                } else {
                    vec3 lobe = gi_lobes(surface.worldNormal,surface.worldView,r);
                    vertexLow = vertexLow*(1.0-var_curve)+lobe;
                    vertexHigh = vertexHigh*(1.0-var_curve)+lobe;
                }
            }
            if (!reconstructed) {
                reflection = vertexLow;
                broad = vertexHigh;
            }
            else {
                reflection = mix(reflection, vertexLow, vertexWeight);
                broad = mix(broad, vertexHigh, vertexWeight);
            }
            float low = upper ? GI_MID : GI_SMOOTH;
            float high = upper ? GI_ROUGH : GI_MID;
            float t = clamp((r-low)/(high-low),0.0,1.0);
            // The older link solver integrates a dielectric Fresnel term
            // per ray. Approximate a change of material by the ratio of
            // integrated responses, leaving dielectrics unchanged.
            reflection = mix(reflection,broad,t) * (response / max(dielectric,vec3(1e-5)));
            lighting.indirect.specular = reflection;
        }
        if (gi_screen.x > 0.0) {
            reflection = gi_screen_reflection(surface,r,reflection,response);
            lighting.indirect.specular = reflection;
        }
#endif
#endif
#endif
    }
#if !defined(EDITOR) && !defined(GI_PROBE_RECEIVER)
    if (gi_screen.x < 0.0) {
        out_fragColor = gi_screen.x == -3.0 ? vec4(0.0) : vec4(inputs.baseColor.rgb, -surface.position.z);
        return;
    }
#endif
    vec3 color = pbr_compose_lighting(inputs,lighting,visibility,visibility);
#ifndef EDITOR
#ifdef GI_DIFFUSE_ONLY
    if (gi_settings.y == 4.0) color = vec3(0.0);
#else
    if (gi_settings.y == 4.0) color = reflection * gi_gloss.y;
#endif
    if (gi_settings.y == 1.0) color = bounce * visibility;
    if (gi_settings.y == 5.0) color = bounce * visibility * 8.0;
    if (gi_settings.y == 2.0) color = mix(vec3(1,0,0.25),vec3(0.02,0.7,0.35),var_gi.a);
    if (gi_settings.y == 7.0) {
        color = (var_gi_anchor & GI_PREBOUND) != 0u ? vec3(0.02,0.8,0.25) :
            ((var_gi_anchor & GI_ANCHOR_MASK) != 0u ? vec3(0.02,0.2,1.0) : vec3(1,0,0.25));
    }
    if (gi_settings.y == 3.0) {
        color = reconstructed ? vec3(0,1,0) : (var_gi.a > 0.999 ? vec3(0,0,1) : vec3(1,0,0));
#ifdef GI_ADAPTIVE
        if (var_fixed.w >= 0.999) color = vec3(1,1,0);
#endif
    }
#endif
#if defined(GI_HALF_SSR) && !defined(EDITOR)
    out_normal = gi_pack_normal(surface.normal,roughness,visibility);
#ifdef GI_PROBE_HALF
    // Polished surfaces already have full-rate probes. Keep all forward
    // pixels between the SSR (<0.50) and rough (>=0.55) resolve ranges.
    bool deferred = deferRough;
    out_normal.a = deferred ? roughness : 0.52;
#else
    // A hit sees the shaded surface, including its diffuse bounce. Keep
    // view-dependent reflections and debug colors out of the source.
    vec3 source = inputs.unlit ? inputs.baseColor.rgb :
        lighting.direct.diffuse + visibility * bounce + inputs.emissive;
    out_source = gi_pack_hdr(source);
    bool deferred = roughness < 0.5;
#ifdef GI_DEFER_ROUGH
    deferred = deferred || deferRough;
    // 0.52 marks forward-shaded rough pixels. Keep polished pixels
    // below the 0.5 boundary after RGBA8 quantization.
    out_normal.a = deferRough ? roughness : (roughness < 0.5 ? roughness : 0.52);
#else
    if (deferred) out_normal.a = min(out_normal.a,254.0/255.0);
#endif
#endif
    if (deferred && gi_settings.y == 4.0) color = vec3(0.0);
    out_probe = deferred ? gi_pack_probe(reflection,response) : vec4(0.0);
    // The depth attachment supplies view Z. Use the same shared exponent
    // as the hit radiance to keep the separate scene color in four bytes.
    // Encode the square root so that a bright red emitter does not
    // quantize the dimmer green and blue channels to zero.
    out_fragColor = gi_pack_hdr(sqrt(max(color,vec3(0.0))));
#else
    out_fragColor = vec4(drp_output(color),pbr_get_alpha(inputs));
#endif
}
