#version 430
#include "/drp/shaders/clustered_config.glsl"
#define MAX_LIGHT_COUNT DRP_CLUSTER_LIGHT_CAPACITY
#include "/builtins/materials/lighting.glsl"
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/lighting.glsl"
layout(std430,set=2,binding=7) readonly buffer TransferQuadrature { float samples_data[]; };
layout(std430,set=2,binding=8) readonly buffer TransferLight { vec4 light_data[]; };

layout(std430,set=2,binding=11) writeonly buffer VolumeField { vec4 field[]; };
layout(std140,set=0,binding=0) uniform VolumeSolve {
    vec4 gi_gains;
    vec4 gi_volume_options;
    vec4 volume_sky;   // sky radiance and daylight fraction
    vec4 volume_sun;   // direction toward the sun, optional scene parameter
    vec4 volume_fill;  // residual light, optional scene parameter
};
#include "/drp/features/gi/volume_sky.glsl"
#include "/drp/features/gi/volume_project.glsl"
