// Only used with the selective local atlas. The reduced pass and
// full-size edge fallback must use exactly the same probe function.
#include "/drp/features/gi/graph.glsl"
#include "/drp/features/gi/lighting.glsl"
#include "/drp/features/gi/gloss.glsl"
#include "/drp/features/gi/reflections.glsl"
uniform GiRough {
    mat4 gi_camera_world;
    vec4 gi_gloss;
    vec4 gi_rough_grid; // half extent, packed layout flag, quarter-rate roughness threshold
};

vec4 gi_rough_lighting(vec3 p, vec3 n, float roughness)
{
    vec3 world = (gi_camera_world*vec4(p,1.0)).xyz;
    mat3 rotation = mat3(gi_camera_world);
    return gi_probe_components(world,rotation*n,rotation*normalize(-p),roughness,gi_gloss);
}
