#version 430
#define DRP_SHADOWS
#define DRP_COVERAGE PBR_ALPHA_OPAQUE
#include "/drp/shaders/clustered_config.glsl"
#ifdef EDITOR
#define MAX_LIGHT_COUNT 8
#else
#define MAX_LIGHT_COUNT DRP_CLUSTER_LIGHT_CAPACITY
#endif

#include "/drp/shaders/gltf_surface.glsl"
#include "/builtins/materials/gltf_lighting.glsl"
#ifndef EDITOR
#include "/drp/shaders/clustered_pbr.glsl"
#include "/drp/shaders/shadows.glsl"
#endif
#include "/drp/shaders/output.glsl"
#include "/drp/shaders/ambient_occlusion.glsl"
#include "/drp/shaders/clustered_surface.glsl"
