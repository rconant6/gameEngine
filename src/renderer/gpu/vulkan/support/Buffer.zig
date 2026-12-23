//! A host-visible buffer that stays mapped for its whole life. The CPU writes it
//! every frame and the GPU reads it once, so there is no staging copy.
const vk = @import("../c_bridge.zig").c;
const log = @import("debug").log;
const Device = @import("Device.zig");
const PhysicalDevice = @import("PhysicalDevice.zig");
const memory = @import("memory.zig");

const Self = @This();

handle: *vk.struct_VkBuffer_T,
mem: *vk.struct_VkDeviceMemory_T,
mapped: [*]u8,
size: usize,

pub fn init(dev: Device, gpu: PhysicalDevice, size: usize, usage: vk.VkBufferUsageFlags) !Self {
    var info: vk.VkBufferCreateInfo = .{};
    info.sType = vk.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO;
    info.size = size;
    info.usage = usage;
    info.sharingMode = vk.VK_SHARING_MODE_EXCLUSIVE;

    var handle: vk.VkBuffer = null;
    if (vk.vkCreateBuffer(dev.handle, &info, null, &handle) != vk.VK_SUCCESS)
        return error.VkBufferCreationFailed;
    errdefer vk.vkDestroyBuffer(dev.handle, handle, null);

    var reqs: vk.VkMemoryRequirements = undefined;
    vk.vkGetBufferMemoryRequirements(dev.handle, handle, &reqs);
    // COHERENT: writes reach the GPU without an explicit flush.
    const mem = try memory.allocate(
        dev,
        gpu,
        reqs,
        vk.VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | vk.VK_MEMORY_PROPERTY_HOST_COHERENT_BIT,
    );
    errdefer vk.vkFreeMemory(dev.handle, mem, null);

    if (vk.vkBindBufferMemory(dev.handle, handle, mem, 0) != vk.VK_SUCCESS)
        return error.VkBufferBindFailed;

    var mapped: ?*anyopaque = null;
    if (vk.vkMapMemory(dev.handle, mem, 0, vk.VK_WHOLE_SIZE, 0, &mapped) != vk.VK_SUCCESS)
        return error.VkMemoryMapFailed;

    return .{ .handle = handle.?, .mem = mem, .mapped = @ptrCast(mapped.?), .size = size };
}

pub fn deinit(self: Self, dev: Device) void {
    vk.vkDestroyBuffer(dev.handle, self.handle, null);
    vk.vkFreeMemory(dev.handle, self.mem, null); // also unmaps
}

/// Copy whole items to the start of the buffer. Returns how many fit; an
/// overflow is logged and truncated rather than written past the end.
pub fn write(self: Self, comptime T: type, items: []const T, label: []const u8) usize {
    const count = @min(items.len, self.size / @sizeOf(T));
    if (count < items.len) {
        log.err(
            .renderer,
            "{s} buffer overflow: {d} items, room for {d}; truncating",
            .{ label, items.len, count },
        );
    }
    const bytes = @as([*]const u8, @ptrCast(items.ptr))[0 .. count * @sizeOf(T)];
    @memcpy(self.mapped[0..bytes.len], bytes);
    return count;
}
