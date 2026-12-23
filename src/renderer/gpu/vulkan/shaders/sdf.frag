#version 450

// Coverage glyphs: the R channel is coverage; tint by vertex color, scale alpha
// by coverage.

layout(set = 1, binding = 0) uniform sampler2D tex;

layout(location = 0) in vec2 inTexcoord;
layout(location = 1) in vec4 inColor;
layout(location = 0) out vec4 outColor;

void main() {
    outColor = vec4(inColor.rgb, inColor.a * texture(tex, inTexcoord).r);
}
