// Warm 4200K Night Light screen shader for Hyprland
#version 300 es
precision highp float;

in vec2 v_texcoord;
layout(location = 0) out vec4 fragColor;
uniform sampler2D tex;

void main() {
    vec4 pixColor = texture(tex, v_texcoord);
    // Gentle 4200K warm circadian tint (preserves contrast while cutting harsh blue light)
    pixColor.r *= 1.00;
    pixColor.g *= 0.89;
    pixColor.b *= 0.72;
    fragColor = pixColor;
}
