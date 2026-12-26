#version 140
in vec2 var_texcoord0;
out vec4 out_fragColor;
uniform sampler2D taa_color;
uniform sampler2D taa_history;

void main() {
    // History alpha carries depth. Preserve the current LDR scene's coverage.
    out_fragColor = vec4(textureLod(taa_history, var_texcoord0, 0.0).rgb,
                         textureLod(taa_color, var_texcoord0, 0.0).a);
}
