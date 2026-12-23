#version 450

// Shapes & sprites: texel * vertex color. Untextured shapes sample the 1x1
// white texel, so this is just the vertex color.

layout(set = 1, binding = 0) uniform sampler2D tex;

layout(location = 0) in vec2 inTexcoord;
layout(location = 1) in vec4 inColor;
layout(location = 0) out vec4 outColor;

void main() {
    outColor = texture(tex, inTexcoord) * inColor;
}
