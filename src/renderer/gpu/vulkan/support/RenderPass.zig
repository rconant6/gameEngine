//! One pass: draw into a multisampled image, then resolve it into the swapchain
//! image that gets presented.
const vk = @import("../c_bridge.zig").c;
const Device = @import("Device.zig");

const Self = @This();

handle: *vk.struct_VkRenderPass_T,
/// 4x color is the one multisample count every Vulkan device must support.
samples: vk.VkSampleCountFlagBits = vk.VK_SAMPLE_COUNT_4_BIT,

pub fn init(dev: Device, fmt: vk.VkFormat) !Self {
    var self: Self = .{ .handle = undefined };

    var attachments: [2]vk.VkAttachmentDescription = @splat(.{});
    // 0: multisampled target. Only the resolved copy is kept.
    attachments[0].format = fmt;
    attachments[0].samples = self.samples;
    attachments[0].loadOp = vk.VK_ATTACHMENT_LOAD_OP_CLEAR;
    attachments[0].storeOp = vk.VK_ATTACHMENT_STORE_OP_DONT_CARE;
    attachments[0].stencilLoadOp = vk.VK_ATTACHMENT_LOAD_OP_DONT_CARE;
    attachments[0].stencilStoreOp = vk.VK_ATTACHMENT_STORE_OP_DONT_CARE;
    attachments[0].initialLayout = vk.VK_IMAGE_LAYOUT_UNDEFINED;
    attachments[0].finalLayout = vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL;
    // 1: swapchain image, fully overwritten by the resolve.
    attachments[1].format = fmt;
    attachments[1].samples = vk.VK_SAMPLE_COUNT_1_BIT;
    attachments[1].loadOp = vk.VK_ATTACHMENT_LOAD_OP_DONT_CARE;
    attachments[1].storeOp = vk.VK_ATTACHMENT_STORE_OP_STORE;
    attachments[1].stencilLoadOp = vk.VK_ATTACHMENT_LOAD_OP_DONT_CARE;
    attachments[1].stencilStoreOp = vk.VK_ATTACHMENT_STORE_OP_DONT_CARE;
    attachments[1].initialLayout = vk.VK_IMAGE_LAYOUT_UNDEFINED;
    attachments[1].finalLayout = vk.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR;

    const color_ref: vk.VkAttachmentReference = .{
        .attachment = 0,
        .layout = vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
    };
    const resolve_ref: vk.VkAttachmentReference = .{
        .attachment = 1,
        .layout = vk.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
    };

    var subpass_desc: vk.VkSubpassDescription = .{};
    subpass_desc.pipelineBindPoint = vk.VK_PIPELINE_BIND_POINT_GRAPHICS;
    subpass_desc.colorAttachmentCount = 1;
    subpass_desc.pColorAttachments = &color_ref;
    subpass_desc.pResolveAttachments = &resolve_ref;

    // Frames in flight share the multisampled image, so wait for the previous
    // frame's writes to it as well as for the acquired swapchain image.
    var subpass_dep: vk.VkSubpassDependency = .{};
    subpass_dep.srcSubpass = vk.VK_SUBPASS_EXTERNAL;
    subpass_dep.dstSubpass = 0;
    subpass_dep.srcStageMask = vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    subpass_dep.srcAccessMask = vk.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
    subpass_dep.dstStageMask = vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    subpass_dep.dstAccessMask = vk.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;

    var create_info: vk.VkRenderPassCreateInfo = .{};
    create_info.sType = vk.VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO;
    create_info.attachmentCount = attachments.len;
    create_info.pAttachments = &attachments;
    create_info.subpassCount = 1;
    create_info.pSubpasses = &subpass_desc;
    create_info.dependencyCount = 1;
    create_info.pDependencies = &subpass_dep;

    var handle: vk.VkRenderPass = null;
    if (vk.vkCreateRenderPass(dev.handle, &create_info, null, &handle) != vk.VK_SUCCESS)
        return error.RenderPassCreationFailed;

    self.handle = handle.?;
    return self;
}

pub fn deinit(self: *Self, dev: Device) void {
    vk.vkDestroyRenderPass(dev.handle, self.handle, null);
}
