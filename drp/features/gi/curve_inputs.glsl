layout(std430, set=2, binding=8) readonly buffer TransferLight { vec4 light_data[]; };
in highp vec2 texcoord1;
#include "/drp/features/gi/lighting.glsl"
flat out highp uint var_gi_anchor;
// LightBuffer can remain bound in set 0 after compute or shadow passes.
// Keep both receiver blocks above slots 0-2, even when the GI filter is skipped.
out highp float var_curve;
#ifdef GI_PROBE_RECEIVER
layout(std140, set=0, binding=3) uniform GiTransform { highp mat4 gi_world; vec4 gi_lookup; };
#else
layout(std140, set=0, binding=3) uniform GiTransform { highp mat4 gi_world; vec4 gi_lookup; vec4 gi_vertex_gloss; vec4 gi_vertex_gains; };
#include "/drp/features/gi/gloss.glsl"
out highp vec3 var_gloss;
out highp vec3 var_broad;
out highp vec3 var_mid;
out highp vec4 gi_curve0;
out highp vec4 gi_curve1;
out highp vec4 gi_curve2;
out highp vec4 gi_curve3;
out highp vec4 gi_curve4;
out highp vec4 gi_curve5;
out highp vec4 gi_curve6;
out highp vec4 gi_curve7;
out highp vec4 gi_curve8;
out highp vec4 gi_curve9;
out highp vec4 gi_curve10;
out highp vec4 gi_curve11;
#endif
