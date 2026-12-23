//! What the shaders can see, in two sets:
//!   set 0: the frame's transform buffer (vertex stage), bound once per frame
//!   set 1: one texture (fragment stage), rebound when the draw's texture changes
const vk = @import("../c_bridge.zig").c;
const Device = @import("Device.zig");
const Buffer = @import("Buffer.zig");
const frames_in_flight = @import("constants.zig").frames_in_flight;

const Self = @This();

/// Fixed pool: textures live as long as the renderer, so sets are never recycled.
const max_textures = 1024;

pool: *vk.struct_VkDescriptorPool_T,
xform_layout: *vk.struct_VkDescriptorSetLayout_T,
texture_layout: *vk.struct_VkDescriptorSetLayout_T,
sampler: *vk.struct_VkSampler_T,

pub fn init(dev: Device) !Self {
    const xform_layout = try createLayout(
        dev,
        vk.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER,
        vk.VK_SHADER_STAGE_VERTEX_BIT,
    );
    errdefer vk.vkDestroyDescriptorSetLayout(dev.handle, xform_layout, null);
    const texture_layout = try createLayout(
        dev,
        vk.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,
        vk.VK_SHADER_STAGE_FRAGMENT_BIT,
    );
    errdefer vk.vkDestroyDescriptorSetLayout(dev.handle, texture_layout, null);

    const sizes = [_]vk.VkDescriptorPoolSize{
        .{ .type = vk.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = frames_in_flight },
        .{ .type = vk.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, .descriptorCount = max_textures },
    };
    var pool_info: vk.VkDescriptorPoolCreateInfo = .{};
    pool_info.sType = vk.VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO;
    pool_info.maxSets = frames_in_flight + max_textures;
    pool_info.poolSizeCount = sizes.len;
    pool_info.pPoolSizes = &sizes;
    var pool: vk.VkDescriptorPool = null;
    if (vk.vkCreateDescriptorPool(dev.handle, &pool_info, null, &pool) != vk.VK_SUCCESS)
        return error.VkDescriptorPoolCreationFailed;
    errdefer vk.vkDestroyDescriptorPool(dev.handle, pool, null);

    // Same filtering as tex_sampler in shaders.metal.
    var sampler_info: vk.VkSamplerCreateInfo = .{};
    sampler_info.sType = vk.VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO;
    sampler_info.magFilter = vk.VK_FILTER_NEAREST;
    sampler_info.minFilter = vk.VK_FILTER_LINEAR;
    sampler_info.addressModeU = vk.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    sampler_info.addressModeV = vk.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    sampler_info.addressModeW = vk.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
    var sampler: vk.VkSampler = null;
    if (vk.vkCreateSampler(dev.handle, &sampler_info, null, &sampler) != vk.VK_SUCCESS)
        return error.VkSamplerCreationFailed;

    return .{
        .pool = pool.?,
        .xform_layout = xform_layout,
        .texture_layout = texture_layout,
        .sampler = sampler.?,
    };
}

pub fn deinit(self: Self, dev: Device) void {
    vk.vkDestroySampler(dev.handle, self.sampler, null);
    vk.vkDestroyDescriptorPool(dev.handle, self.pool, null);
    vk.vkDestroyDescriptorSetLayout(dev.handle, self.texture_layout, null);
    vk.vkDestroyDescriptorSetLayout(dev.handle, self.xform_layout, null);
}

pub fn allocXforms(self: Self, dev: Device, buffer: Buffer) !vk.VkDescriptorSet {
    const set = try self.alloc(dev, self.xform_layout);
    const info: vk.VkDescriptorBufferInfo = .{
        .buffer = buffer.handle,
        .offset = 0,
        .range = vk.VK_WHOLE_SIZE,
    };
    var write: vk.VkWriteDescriptorSet = .{};
    write.sType = vk.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
    write.dstSet = set;
    write.descriptorCount = 1;
    write.descriptorType = vk.VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
    write.pBufferInfo = &info;
    vk.vkUpdateDescriptorSets(dev.handle, 1, &write, 0, null);
    return set;
}

pub fn allocTexture(self: Self, dev: Device, view: *vk.struct_VkImageView_T) !vk.VkDescriptorSet {
    const set = try self.alloc(dev, self.texture_layout);
    const info: vk.VkDescriptorImageInfo = .{
        .sampler = self.sampler,
        .imageView = view,
        .imageLayout = vk.VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
    };
    var write: vk.VkWriteDescriptorSet = .{};
    write.sType = vk.VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET;
    write.dstSet = set;
    write.descriptorCount = 1;
    write.descriptorType = vk.VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
    write.pImageInfo = &info;
    vk.vkUpdateDescriptorSets(dev.handle, 1, &write, 0, null);
    return set;
}

fn alloc(self: Self, dev: Device, layout: *vk.struct_VkDescriptorSetLayout_T) !vk.VkDescriptorSet {
    const layouts = [_]vk.VkDescriptorSetLayout{layout};
    var info: vk.VkDescriptorSetAllocateInfo = .{};
    info.sType = vk.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO;
    info.descriptorPool = self.pool;
    info.descriptorSetCount = layouts.len;
    info.pSetLayouts = &layouts;
    var set: vk.VkDescriptorSet = null;
    if (vk.vkAllocateDescriptorSets(dev.handle, &info, &set) != vk.VK_SUCCESS)
        return error.VkDescriptorSetAllocationFailed;
    return set;
}

fn createLayout(
    dev: Device,
    kind: vk.VkDescriptorType,
    stage: vk.VkShaderStageFlags,
) !*vk.struct_VkDescriptorSetLayout_T {
    var binding: vk.VkDescriptorSetLayoutBinding = .{};
    binding.binding = 0;
    binding.descriptorType = kind;
    binding.descriptorCount = 1;
    binding.stageFlags = stage;
    var info: vk.VkDescriptorSetLayoutCreateInfo = .{};
    info.sType = vk.VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO;
    info.bindingCount = 1;
    info.pBindings = &binding;
    var layout: vk.VkDescriptorSetLayout = null;
    if (vk.vkCreateDescriptorSetLayout(dev.handle, &info, null, &layout) != vk.VK_SUCCESS)
        return error.VkDescriptorSetLayoutCreationFailed;
    return layout.?;
}
