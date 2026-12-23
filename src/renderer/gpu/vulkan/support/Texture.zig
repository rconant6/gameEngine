//! A sampled image plus the descriptor set that binds it. Draws switch textures
//! by binding `set`, so one Texture is all the renderer needs to hold.
const vk = @import("../c_bridge.zig").c;
const Device = @import("Device.zig");
const PhysicalDevice = @import("PhysicalDevice.zig");
const CommandPool = @import("CommandPool.zig");
const Buffer = @import("Buffer.zig");
const Descriptors = @import("Descriptors.zig");
const Image = @import("Image.zig");

const Self = @This();

image: Image,
set: vk.VkDescriptorSet,
bytes_per_pixel: u32,
layout: vk.VkImageLayout = vk.VK_IMAGE_LAYOUT_UNDEFINED,

pub fn init(
    dev: Device,
    gpu: PhysicalDevice,
    descriptors: Descriptors,
    width: u32,
    height: u32,
    format: vk.VkFormat,
    bytes_per_pixel: u32,
) !Self {
    const image = try Image.init(dev, gpu, .{
        .width = width,
        .height = height,
        .format = format,
        .usage = vk.VK_IMAGE_USAGE_SAMPLED_BIT | vk.VK_IMAGE_USAGE_TRANSFER_DST_BIT,
    });
    errdefer image.deinit(dev);

    return .{
        .image = image,
        .set = try descriptors.allocTexture(dev, image.view),
        .bytes_per_pixel = bytes_per_pixel,
    };
}

pub fn deinit(self: Self, dev: Device) void {
    self.image.deinit(dev); // the set goes with its pool
}

/// Copy pixels in and wait for the copy. Frames already submitted finish reading
/// the old contents first: the barrier orders this copy after their sampling.
pub fn upload(
    self: *Self,
    dev: Device,
    gpu: PhysicalDevice,
    cmd_pool: CommandPool,
    width: u32,
    height: u32,
    data: [*]const u8,
    bytes_per_row: u32,
) !void {
    const byte_count = @as(usize, bytes_per_row) * height;
    const staging = try Buffer.init(dev, gpu, byte_count, vk.VK_BUFFER_USAGE_TRANSFER_SRC_BIT);
    defer staging.deinit(dev);
    _ = staging.write(u8, data[0..byte_count], "staging");

    const cmd = try cmd_pool.beginOnce(dev);
    self.transition(cmd, vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL);

    var region: vk.VkBufferImageCopy = .{};
    region.bufferRowLength = bytes_per_row / self.bytes_per_pixel; // in texels
    region.imageSubresource = .{
        .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT,
        .mipLevel = 0,
        .baseArrayLayer = 0,
        .layerCount = 1,
    };
    region.imageExtent = .{ .width = width, .height = height, .depth = 1 };
    vk.vkCmdCopyBufferToImage(
        cmd,
        staging.handle,
        self.image.handle,
        vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
        1,
        &region,
    );

    self.transition(cmd, vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL);
    try cmd_pool.submitOnce(dev, cmd);
}

fn transition(self: *Self, cmd: vk.VkCommandBuffer, to: vk.VkImageLayout) void {
    const to_copy = to == vk.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
    const sampling = vk.VK_PIPELINE_STAGE_FRAGMENT_SHADER_BIT;
    const copying = vk.VK_PIPELINE_STAGE_TRANSFER_BIT;

    var barrier: vk.VkImageMemoryBarrier = .{};
    barrier.sType = vk.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER;
    barrier.oldLayout = self.layout;
    barrier.newLayout = to;
    barrier.srcAccessMask = if (to_copy) 0 else vk.VK_ACCESS_TRANSFER_WRITE_BIT;
    barrier.dstAccessMask = if (to_copy) vk.VK_ACCESS_TRANSFER_WRITE_BIT else vk.VK_ACCESS_SHADER_READ_BIT;
    barrier.srcQueueFamilyIndex = vk.VK_QUEUE_FAMILY_IGNORED;
    barrier.dstQueueFamilyIndex = vk.VK_QUEUE_FAMILY_IGNORED;
    barrier.image = self.image.handle;
    barrier.subresourceRange = Image.color_range;

    vk.vkCmdPipelineBarrier(
        cmd,
        if (to_copy) sampling else copying,
        if (to_copy) copying else sampling,
        0,
        0,
        null,
        0,
        null,
        1,
        &barrier,
    );
    self.layout = to;
}
