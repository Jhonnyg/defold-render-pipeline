#version 430
#include "/drp/features/gi/hybrid.glsl"
#include "/drp/features/gi/trace.glsl"
#include "/drp/features/hdr/tonemap.glsl"
uniform sampler2D gi_probe;
#include "/drp/features/gi/hit_filter.glsl"
uniform sampler2D gi_source;
#include "/drp/features/gi/hybrid_resolve.glsl"
