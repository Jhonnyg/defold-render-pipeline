#version 430
#extension GL_EXT_samplerless_texture_functions : enable
#include "/drp/shaders/clustered_config.glsl"
#define MAX_LIGHT_COUNT DRP_CLUSTER_LIGHT_CAPACITY
#include "/builtins/materials/lighting.glsl"
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/sun.glsl"
#include "/drp/features/gi/spot.glsl"
layout(std430, set=2, binding=7) readonly buffer TransferQuadrature { float samples_data[]; };
layout(std430, set=2, binding=8) buffer TransferLight { vec4 light_data[]; };
layout(local_size_x=128) in;
#define GI_DIRECTIONAL_SKY
#include "/drp/features/gi/lighting.glsl"
#include "/drp/features/gi/contact.glsl"
layout(std140,set=0,binding=0) uniform VolumeSource {
    vec4 volume_key;
    vec4 volume_sky;
    vec4 volume_sun;
    vec4 gi_gains;
    vec4 gi_refresh; // X requests outgoing patch radiance for probe relighting.
    vec4 gi_transfer;
    vec4 gi_poses[16];
    vec4 gi_emission[8];
};
#include "/drp/features/gi/volume_sky.glsl"
vec3 sky_at_tap(uint packedSky) {
    // The upper byte is the visible fraction in sixteenths. The lower
    // three are a signed mean direction encoded with a bias of 128.
    vec3 meanDir=(vec3(uvec3(packedSky,packedSky>>8u,packedSky>>16u)&255u)-128.0)/127.0;
    return volume_daylight(meanDir)*(float(packedSky>>24u)/16.);
}
#include "/drp/features/gi/source_terms.glsl"
