const vk = @import("../c_bridge.zig").c;

/// Same layout as MetalVertex.
pub const Vertex = extern struct {
    position: [2]f32,
    texcoord: [2]f32, // (0, 0) for shapes; real uv for sprites/glyphs
    color: [4]f16, // LINEAR rgba, half precision (sRGB target encodes on write)
    xform_index: u16,
    _pad: u16 = 0,
};

pub const attributes = [_]vk.VkVertexInputAttributeDescription{
    attribute(0, vk.VK_FORMAT_R32G32_SFLOAT, "position"),
    attribute(1, vk.VK_FORMAT_R32G32_SFLOAT, "texcoord"),
    attribute(2, vk.VK_FORMAT_R16G16B16A16_SFLOAT, "color"),
    attribute(3, vk.VK_FORMAT_R16_UINT, "xform_index"),
};

fn attribute(
    location: u32,
    format: vk.VkFormat,
    comptime field: []const u8,
) vk.VkVertexInputAttributeDescription {
    return .{
        .location = location,
        .binding = 0,
        .format = format,
        .offset = @offsetOf(Vertex, field),
    };
}

pub fn make(pos: [2]f32, uv: [2]f32, color: [4]f32, xform_index: u16) Vertex {
    return .{
        .position = pos,
        .texcoord = uv,
        .color = .{
            @floatCast(color[0]),
            @floatCast(color[1]),
            @floatCast(color[2]),
            @floatCast(color[3]),
        },
        .xform_index = xform_index,
    };
}
