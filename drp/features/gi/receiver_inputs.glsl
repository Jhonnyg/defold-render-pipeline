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
out vec4 out_fragColor;
