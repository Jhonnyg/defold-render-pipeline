#include "/drp/shaders/clustered_config.glsl"
#ifdef EDITOR
#define MAX_LIGHT_COUNT 8
#else
#define MAX_LIGHT_COUNT DRP_CLUSTER_LIGHT_CAPACITY
#endif

in highp vec3 var_world;
in highp vec4 var_gi;
#ifdef GI_ADAPTIVE
in highp vec4 var_fixed;
#else
in highp vec3 var_fixed;
#endif
#if defined(GI_HALF_SSR) && !defined(EDITOR)
layout(location=0) out vec4 out_fragColor;
#ifdef GI_PROBE_HALF
layout(location=1) out vec4 out_probe;
layout(location=2) out vec4 out_normal;
#else
layout(location=1) out vec4 out_source;
layout(location=2) out vec4 out_probe;
layout(location=3) out vec4 out_normal;
#endif
#else
out vec4 out_fragColor;
#endif
