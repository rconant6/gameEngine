const vk = @import("../c_bridge.zig").c;
const Device = @import("Device.zig");
const PhysicalDevice = @import("PhysicalDevice.zig");

/// Allocate memory that satisfies `reqs` from a heap with every flag in `flags`.
pub fn allocate(
    dev: Device,
    gpu: PhysicalDevice,
    reqs: vk.VkMemoryRequirements,
    flags: vk.VkMemoryPropertyFlags,
) !*vk.struct_VkDeviceMemory_T {
    var info: vk.VkMemoryAllocateInfo = .{};
    info.sType = vk.VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO;
    info.allocationSize = reqs.size;
    info.memoryTypeIndex = try findType(gpu, reqs.memoryTypeBits, flags);

    var memory: vk.VkDeviceMemory = null;
    if (vk.vkAllocateMemory(dev.handle, &info, null, &memory) != vk.VK_SUCCESS)
        return error.VkMemoryAllocationFailed;
    return memory.?;
}

fn findType(gpu: PhysicalDevice, allowed: u32, flags: vk.VkMemoryPropertyFlags) !u32 {
    var props: vk.VkPhysicalDeviceMemoryProperties = undefined;
    vk.vkGetPhysicalDeviceMemoryProperties(gpu.handle, &props);

    for (props.memoryTypes[0..props.memoryTypeCount], 0..) |mem_type, i| {
        const is_allowed = allowed & (@as(u32, 1) << @intCast(i)) != 0;
        if (is_allowed and mem_type.propertyFlags & flags == flags) return @intCast(i);
    }
    return error.NoSuitableMemoryType;
}
