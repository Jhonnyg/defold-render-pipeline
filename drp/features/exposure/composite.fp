#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D texture0;
uniform sampler2D bloom_color;
uniform sampler2D exposure_state;
uniform fs_tonemap_uniforms
{
    // x: EV compensation, yzw: linear bloom tint times intensity.
    vec4 hdr_settings;
};

#include "/drp/features/hdr/tonemap.glsl"
#include "/drp/features/film/film.glsl"
#include "/drp/features/hdr/composite.glsl"

void main()
{
#ifdef EDITOR
    discard;
#else
    vec3 display = drp_tonemap(drp_scene_with_bloom(var_texcoord0), drp_auto_ev());
    out_fragColor = vec4(drp_film(display, var_texcoord0), 1.0);
#endif
}
