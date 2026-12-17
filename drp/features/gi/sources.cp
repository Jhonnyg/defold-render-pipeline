#version 430
#include "/drp/shaders/clustered_config.glsl"
#define MAX_LIGHT_COUNT DRP_CLUSTER_LIGHT_CAPACITY
#include "/builtins/materials/lighting.glsl"
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/sun.glsl"
#include "/drp/features/gi/spot.glsl"
layout(std430, set=2, binding=7) readonly buffer TransferQuadrature { float samples_data[]; };
layout(std430, set=2, binding=8) buffer TransferLight { vec4 light_data[]; };
layout(local_size_x=128) in;
#include "/drp/features/gi/source_terms.glsl"
