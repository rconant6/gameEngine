//! Everything sized to the window: swapchain, multisampled image, framebuffers
//! and the per-image semaphores. A resize replaces this one value.
const std = @import("std");
const Allocator = std.mem.Allocator;
const vk = @import("../c_bridge.zig").c;
const Device = @import("Device.zig");
const Framebuffer = @import("Framebuffer.zig");
const Image = @import("Image.zig");
const PhysicalDevice = @import("PhysicalDevice.zig");
const RenderPass = @import("RenderPass.zig");
const Swapchain = @import("Swapchain.zig");
const Sync = @import("sync.zig");

const Self = @This();

gpa: Allocator,
swapchain: Swapchain,
msaa: Image,
framebuffers: []vk.VkFramebuffer,
render_finished: []vk.VkSemaphore, // one per swapchain image, not per frame

/// Takes ownership of `swapchain`, including when it fails.
pub fn init(
    gpa: Allocator,
    dev: Device,
    gpu: PhysicalDevice,
    render_pass: RenderPass,
    swapchain: Swapchain,
) !Self {
    var sc = swapchain;
    errdefer sc.deinit(dev);

    const msaa = try Image.init(dev, gpu, .{
        .width = sc.extent.width,
        .height = sc.extent.height,
        .format = sc.format,
        .usage = vk.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | vk.VK_IMAGE_USAGE_TRANSIENT_ATTACHMENT_BIT,
        .samples = render_pass.samples,
    });
    errdefer msaa.deinit(dev);

    const framebuffers = try Framebuffer.init(gpa, dev, render_pass, msaa.view, sc.views, sc.extent);
    errdefer Framebuffer.deinit(gpa, dev, framebuffers);

    return .{
        .gpa = gpa,
        .swapchain = sc,
        .msaa = msaa,
        .framebuffers = framebuffers,
        .render_finished = try Sync.initRenderFinished(gpa, dev, sc.images.len),
    };
}

/// The device must be idle.
pub fn deinit(self: *Self, dev: Device) void {
    Sync.deinitRenderFinished(self.gpa, dev, self.render_finished);
    Framebuffer.deinit(self.gpa, dev, self.framebuffers);
    self.msaa.deinit(dev);
    self.swapchain.deinit(dev);
}
