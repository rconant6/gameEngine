#version 450

// Mirrors vertex_main in platform/macos/swift/shaders.metal.

// 24-byte stride to match Zig LocalXform (6x f32). A vec4 here would force
// 16-byte alignment -> 32B stride -> misreads past index 0.
struct LocalXform {
    vec2 m0; // m00, m01
    vec2 m1; // m10, m11
    vec2 t;  // tx, ty
};

layout(std430, set = 0, binding = 0) readonly buffer Xforms {
    LocalXform xforms[];
};

// ClipMap: 16 bytes, pushed when the draw's space changes.
layout(push_constant) uniform Clip {
    vec2 scale;
    vec2 offset;
} clip;

layout(location = 0) in vec2 inPosition;
layout(location = 1) in vec2 inTexcoord;
layout(location = 2) in vec4 inColor;
layout(location = 3) in uint inXform;

layout(location = 0) out vec2 outTexcoord;
layout(location = 1) out vec4 outColor;

void main() {
    LocalXform xf = xforms[inXform];
    vec2 world = vec2(dot(xf.m0, inPosition), dot(xf.m1, inPosition)) + xf.t;

    // Clip space is y-up here, as on Metal; the viewport does Vulkan's y-flip.
    gl_Position = vec4(world * clip.scale + clip.offset, 0.0, 1.0);
    outTexcoord = inTexcoord;
    outColor = inColor;
}
