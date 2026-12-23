const vk = @import("../c_bridge.zig").c;
const Device = @import("Device.zig");
const PhysicalDevice = @import("PhysicalDevice.zig");

const frames_in_flight = @import("constants.zig").frames_in_flight;

pool: *vk.struct_VkCommandPool_T,
buffers: [frames_in_flight]vk.VkCommandBuffer,

const Self = @This();

pub fn init(dev: Device, gpu: PhysicalDevice) !Self {
    var pool: vk.VkCommandPool = null;
    var create_info: vk.struct_VkCommandPoolCreateInfo = .{};
    create_info.sType = vk.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
    create_info.flags = vk.VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
    create_info.queueFamilyIndex = gpu.queue_families.graphics;
    if (vk.vkCreateCommandPool(dev.handle, &create_info, null, &pool) != vk.VK_SUCCESS)
        return error.UnableToCreateCommandPool;

    var buffers: [frames_in_flight]vk.VkCommandBuffer = undefined;
    var allocate_info: vk.VkCommandBufferAllocateInfo = .{};
    allocate_info.sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
    allocate_info.commandBufferCount = frames_in_flight;
    allocate_info.commandPool = pool;
    allocate_info.level = vk.VK_COMMAND_BUFFER_LEVEL_PRIMARY;
    if (vk.vkAllocateCommandBuffers(dev.handle, &allocate_info, &buffers) != vk.VK_SUCCESS)
        return error.UnableToAllocateCommandBuffers;

    return .{
        .buffers = buffers,
        .pool = pool.?,
    };
}

/// Start a throwaway command buffer. End it with `submitOnce`.
pub fn beginOnce(self: Self, dev: Device) !vk.VkCommandBuffer {
    var alloc_info: vk.VkCommandBufferAllocateInfo = .{};
    alloc_info.sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
    alloc_info.commandPool = self.pool;
    alloc_info.level = vk.VK_COMMAND_BUFFER_LEVEL_PRIMARY;
    alloc_info.commandBufferCount = 1;
    var cmd: vk.VkCommandBuffer = null;
    if (vk.vkAllocateCommandBuffers(dev.handle, &alloc_info, &cmd) != vk.VK_SUCCESS)
        return error.UnableToAllocateCommandBuffers;

    var begin_info: vk.VkCommandBufferBeginInfo = .{};
    begin_info.sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
    begin_info.flags = vk.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    if (vk.vkBeginCommandBuffer(cmd, &begin_info) != vk.VK_SUCCESS)
        return error.UnableToBeginCommandBuffer;
    return cmd;
}

/// Submit a `beginOnce` buffer, wait for the GPU to finish it, and free it.
pub fn submitOnce(self: Self, dev: Device, cmd: vk.VkCommandBuffer) !void {
    defer vk.vkFreeCommandBuffers(dev.handle, self.pool, 1, &cmd);
    if (vk.vkEndCommandBuffer(cmd) != vk.VK_SUCCESS)
        return error.UnableToEndCommandBuffer;

    var submit_info: vk.VkSubmitInfo = .{};
    submit_info.sType = vk.VK_STRUCTURE_TYPE_SUBMIT_INFO;
    submit_info.commandBufferCount = 1;
    submit_info.pCommandBuffers = &cmd;
    if (vk.vkQueueSubmit(dev.graphics_queue, 1, &submit_info, null) != vk.VK_SUCCESS)
        return error.FailedToSubmit;
    if (vk.vkQueueWaitIdle(dev.graphics_queue) != vk.VK_SUCCESS)
        return error.FailedToSubmit;
}

pub fn deinit(self: *Self, dev: Device) void {
    vk.vkDestroyCommandPool(dev.handle, self.pool, null);
}
