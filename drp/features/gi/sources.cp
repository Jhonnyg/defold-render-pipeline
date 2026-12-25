#version 430
#extension GL_EXT_samplerless_texture_functions : enable
#include "/drp/shaders/clustered_config.glsl"
#define MAX_LIGHT_COUNT DRP_CLUSTER_LIGHT_CAPACITY
#include "/builtins/materials/lighting.glsl"
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/lighting.glsl"
#include "/drp/features/gi/sun.glsl"
#include "/drp/features/gi/contact.glsl"
#include "/drp/features/gi/spot.glsl"
layout(std430, set=2, binding=7) readonly buffer TransferQuadrature { float samples_data[]; };
layout(std430, set=2, binding=8) buffer TransferLight { vec4 light_data[]; };
layout(std140,set=0,binding=0) uniform GiSources {
    vec4 gi_refresh; // X requests outgoing patch radiance for probe relighting.
    vec4 gi_gains;
    vec4 gi_transfer; // Last emitting slot (one-based), isolate emission, enable emitter bounce, diffuse bounces.
    vec4 gi_poses[16];
    vec4 gi_emission[8];
};
layout(local_size_x=128) in;
#include "/drp/features/gi/source_terms.glsl"
