#version 430
#define GI_PROBE_RECEIVER
#define GI_SKIP_BOUNCE
#define GI_SKIP_BLOCK
#define GI_ATLAS_ONLY
#define GI_PROBE_HALF
#define GI_DEFER_ROUGH
#define GI_HALF_SSR
#define GI_ADAPTIVE
#define GI_ALPHA PBR_ALPHA_OPAQUE
#include "/drp/features/gi/receiver_inputs.glsl"
#include "/drp/shaders/gltf_surface.glsl"
#include "/builtins/materials/gltf_lighting.glsl"
#include "/drp/shaders/output.glsl"
#include "/drp/shaders/ambient_occlusion.glsl"

#ifndef EDITOR
#include "/drp/features/gi/receiver_lighting.glsl"
#define DRP_SURFACE_GI
#include "/drp/shaders/clustered_pbr.glsl"
#endif

#include "/drp/features/gi/shade.glsl"
