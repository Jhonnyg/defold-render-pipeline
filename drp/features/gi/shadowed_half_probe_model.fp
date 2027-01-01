#version 430
#define GI_ATLAS_ONLY
#define GI_PROBE_HALF
#define GI_DEFER_ROUGH
#define GI_HALF_SSR
#define GI_ALPHA PBR_ALPHA_OPAQUE
#include "/drp/features/gi/receiver_inputs.glsl"
#include "/drp/shaders/gltf_surface.glsl"
#include "/builtins/materials/gltf_lighting.glsl"
#include "/drp/shaders/output.glsl"
#include "/drp/shaders/ambient_occlusion.glsl"

#ifndef EDITOR
#include "/drp/features/gi/receiver_lighting.glsl"
#define DRP_SHADOWS
#define GI_MODEL
#define DRP_SURFACE_GI
#include "/drp/shaders/clustered_pbr.glsl"
#include "/drp/shaders/shadows.glsl"
#endif

#include "/drp/features/gi/shade.glsl"
