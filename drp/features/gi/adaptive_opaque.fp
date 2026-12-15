#version 430
#define GI_ADAPTIVE
#define GI_ALPHA PBR_ALPHA_OPAQUE
#include "/drp/shaders/clustered_config.glsl"
#ifdef EDITOR
#define MAX_LIGHT_COUNT 8
#else
#define MAX_LIGHT_COUNT DRP_CLUSTER_LIGHT_CAPACITY
#endif
#include "/drp/shaders/gltf_surface.glsl"
#include "/builtins/materials/gltf_lighting.glsl"
#include "/drp/shaders/output.glsl"
#include "/drp/shaders/ambient_occlusion.glsl"

in highp vec3 var_world;
in highp vec4 var_gi;
in highp vec4 var_fixed;
out vec4 out_fragColor;
#ifndef EDITOR
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/sun.glsl"
#include "/drp/features/gi/spot.glsl"
#include "/drp/features/gi/lighting.glsl"
uniform GiSettings { vec4 gi_settings; vec4 gi_motion; };
#define DRP_SURFACE_GI
#include "/drp/shaders/clustered_pbr.glsl"
#endif

#include "/drp/features/gi/shade.glsl"
