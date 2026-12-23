//! A device-local 2D color image and its view.
const vk = @import("../c_bridge.zig").c;
const Device = @import("Device.zig");
const PhysicalDevice = @import("PhysicalDevice.zig");
const memory = @import("memory.zig");

const Self = @This();

pub const color_range: vk.VkImageSubresourceRange = .{
    .aspectMask = vk.VK_IMAGE_ASPECT_COLOR_BIT,
    .baseMipLevel = 0,
    .levelCount = 1,
    .baseArrayLayer = 0,
    .layerCount = 1,
};

pub const Config = struct {
    width: u32,
    height: u32,
    format: vk.VkFormat,
    usage: vk.VkImageUsageFlags,
    samples: vk.VkSampleCountFlagBits = vk.VK_SAMPLE_COUNT_1_BIT,
};

handle: *vk.struct_VkImage_T,
mem: *vk.struct_VkDeviceMemory_T,
view: *vk.struct_VkImageView_T,

pub fn init(dev: Device, gpu: PhysicalDevice, config: Config) !Self {
    var info: vk.VkImageCreateInfo = .{};
    info.sType = vk.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO;
    info.imageType = vk.VK_IMAGE_TYPE_2D;
    info.format = config.format;
    info.extent = .{ .width = config.width, .height = config.height, .depth = 1 };
    info.mipLevels = 1;
    info.arrayLayers = 1;
    info.samples = config.samples;
    info.tiling = vk.VK_IMAGE_TILING_OPTIMAL;
    info.usage = config.usage;
    info.sharingMode = vk.VK_SHARING_MODE_EXCLUSIVE;
    info.initialLayout = vk.VK_IMAGE_LAYOUT_UNDEFINED;

    var handle: vk.VkImage = null;
    if (vk.vkCreateImage(dev.handle, &info, null, &handle) != vk.VK_SUCCESS)
        return error.VkImageCreationFailed;
    errdefer vk.vkDestroyImage(dev.handle, handle, null);

    var reqs: vk.VkMemoryRequirements = undefined;
    vk.vkGetImageMemoryRequirements(dev.handle, handle, &reqs);
    const mem = try memory.allocate(dev, gpu, reqs, vk.VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT);
    errdefer vk.vkFreeMemory(dev.handle, mem, null);
    if (vk.vkBindImageMemory(dev.handle, handle, mem, 0) != vk.VK_SUCCESS)
        return error.VkImageBindFailed;

    return .{
        .handle = handle.?,
        .mem = mem,
        .view = try createView(dev, handle, config.format),
    };
}

pub fn deinit(self: Self, dev: Device) void {
    vk.vkDestroyImageView(dev.handle, self.view, null);
    vk.vkDestroyImage(dev.handle, self.handle, null);
    vk.vkFreeMemory(dev.handle, self.mem, null);
}

pub fn createView(dev: Device, image: vk.VkImage, format: vk.VkFormat) !*vk.struct_VkImageView_T {
    var info: vk.VkImageViewCreateInfo = .{};
    info.sType = vk.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
    info.image = image;
    info.format = format;
    info.viewType = vk.VK_IMAGE_VIEW_TYPE_2D;
    info.subresourceRange = color_range; // zeroed components = identity swizzle

    var view: vk.VkImageView = null;
    if (vk.vkCreateImageView(dev.handle, &info, null, &view) != vk.VK_SUCCESS)
        return error.UnableToCreateImageViews;
    return view.?;
}
