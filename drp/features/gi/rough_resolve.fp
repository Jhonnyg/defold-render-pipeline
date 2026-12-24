#version 430
#include "/drp/features/gi/hybrid.glsl"
#include "/drp/features/gi/trace.glsl"
#include "/drp/features/hdr/tonemap.glsl"
uniform sampler2D gi_probe;
#include "/drp/features/gi/hit_filter.glsl"
uniform sampler2D gi_source;
#define GI_RESOLVE_ROUGH
#define GI_PROBE_RECEIVER
#define GI_ATLAS_ONLY
#define GI_ROUGH_PASS
#include "/drp/features/gi/rough.glsl"
#include "/drp/features/gi/rough_filter.glsl"
#include "/drp/features/gi/hybrid_resolve.glsl"
