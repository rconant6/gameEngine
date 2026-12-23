//! The two graphics pipelines (shape, sdf). They share everything but the
//! fragment shader, so they share one layout and bindings survive a switch.
const vk = @import("../c_bridge.zig").c;
const Device = @import("Device.zig");
const RenderPass = @import("RenderPass.zig");
const Descriptors = @import("Descriptors.zig");
const vertex = @import("vertex.zig");
const Vertex = vertex.Vertex;

const Self = @This();

// SPIR-V is a stream of u32, so the embedded bytes need 4-byte alignment.
const vert_spv align(4) = @embedFile("unified.vert.spv").*;
const shape_spv align(4) = @embedFile("shape.frag.spv").*;
const sdf_spv align(4) = @embedFile("sdf.frag.spv").*;

layout: *vk.struct_VkPipelineLayout_T,
shape: *vk.struct_VkPipeline_T,
sdf: *vk.struct_VkPipeline_T,

pub fn init(
    dev: Device,
    render_pass: RenderPass,
    descriptors: Descriptors,
    push_constant_size: u32,
) !Self {
    const set_layouts = [_]vk.VkDescriptorSetLayout{
        descriptors.xform_layout,
        descriptors.texture_layout,
    };
    const push_range: vk.VkPushConstantRange = .{
        .stageFlags = vk.VK_SHADER_STAGE_VERTEX_BIT,
        .offset = 0,
        .size = push_constant_size,
    };
    var layout_info: vk.VkPipelineLayoutCreateInfo = .{};
    layout_info.sType = vk.VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO;
    layout_info.setLayoutCount = set_layouts.len;
    layout_info.pSetLayouts = &set_layouts;
    layout_info.pushConstantRangeCount = 1;
    layout_info.pPushConstantRanges = &push_range;
    var layout: vk.VkPipelineLayout = null;
    if (vk.vkCreatePipelineLayout(dev.handle, &layout_info, null, &layout) != vk.VK_SUCCESS)
        return error.VkPipelineLayoutCreationFailed;
    errdefer vk.vkDestroyPipelineLayout(dev.handle, layout, null);

    const vert = try createShader(dev, &vert_spv);
    defer vk.vkDestroyShaderModule(dev.handle, vert, null);
    const shape_frag = try createShader(dev, &shape_spv);
    defer vk.vkDestroyShaderModule(dev.handle, shape_frag, null);
    const sdf_frag = try createShader(dev, &sdf_spv);
    defer vk.vkDestroyShaderModule(dev.handle, sdf_frag, null);

    const shape = try createPipeline(dev, render_pass, layout.?, vert, shape_frag);
    errdefer vk.vkDestroyPipeline(dev.handle, shape, null);
    return .{
        .layout = layout.?,
        .shape = shape,
        .sdf = try createPipeline(dev, render_pass, layout.?, vert, sdf_frag),
    };
}

pub fn deinit(self: Self, dev: Device) void {
    vk.vkDestroyPipeline(dev.handle, self.shape, null);
    vk.vkDestroyPipeline(dev.handle, self.sdf, null);
    vk.vkDestroyPipelineLayout(dev.handle, self.layout, null);
}

fn createShader(dev: Device, code: []align(4) const u8) !*vk.struct_VkShaderModule_T {
    var info: vk.VkShaderModuleCreateInfo = .{};
    info.sType = vk.VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO;
    info.codeSize = code.len;
    info.pCode = @ptrCast(code.ptr);
    var module: vk.VkShaderModule = null;
    if (vk.vkCreateShaderModule(dev.handle, &info, null, &module) != vk.VK_SUCCESS)
        return error.VkShaderModuleCreationFailed;
    return module.?;
}

fn createPipeline(
    dev: Device,
    render_pass: RenderPass,
    layout: *vk.struct_VkPipelineLayout_T,
    vert: *vk.struct_VkShaderModule_T,
    frag: *vk.struct_VkShaderModule_T,
) !*vk.struct_VkPipeline_T {
    var stages: [2]vk.VkPipelineShaderStageCreateInfo = @splat(.{});
    stages[0].sType = vk.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[0].stage = vk.VK_SHADER_STAGE_VERTEX_BIT;
    stages[0].module = vert;
    stages[0].pName = "main";
    stages[1].sType = vk.VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO;
    stages[1].stage = vk.VK_SHADER_STAGE_FRAGMENT_BIT;
    stages[1].module = frag;
    stages[1].pName = "main";

    const binding: vk.VkVertexInputBindingDescription = .{
        .binding = 0,
        .stride = @sizeOf(Vertex),
        .inputRate = vk.VK_VERTEX_INPUT_RATE_VERTEX,
    };
    var vertex_input: vk.VkPipelineVertexInputStateCreateInfo = .{};
    vertex_input.sType = vk.VK_STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO;
    vertex_input.vertexBindingDescriptionCount = 1;
    vertex_input.pVertexBindingDescriptions = &binding;
    vertex_input.vertexAttributeDescriptionCount = vertex.attributes.len;
    vertex_input.pVertexAttributeDescriptions = &vertex.attributes;

    var assembly: vk.VkPipelineInputAssemblyStateCreateInfo = .{};
    assembly.sType = vk.VK_STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO;
    assembly.topology = vk.VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST;

    // Viewport and scissor are dynamic, so a resize never rebuilds a pipeline.
    var viewport: vk.VkPipelineViewportStateCreateInfo = .{};
    viewport.sType = vk.VK_STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO;
    viewport.viewportCount = 1;
    viewport.scissorCount = 1;
    const dynamic_states = [_]vk.VkDynamicState{
        vk.VK_DYNAMIC_STATE_VIEWPORT,
        vk.VK_DYNAMIC_STATE_SCISSOR,
    };
    var dynamic: vk.VkPipelineDynamicStateCreateInfo = .{};
    dynamic.sType = vk.VK_STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO;
    dynamic.dynamicStateCount = dynamic_states.len;
    dynamic.pDynamicStates = &dynamic_states;

    var raster: vk.VkPipelineRasterizationStateCreateInfo = .{};
    raster.sType = vk.VK_STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO;
    raster.polygonMode = vk.VK_POLYGON_MODE_FILL;
    raster.cullMode = vk.VK_CULL_MODE_NONE;
    raster.lineWidth = 1.0;

    var multisample: vk.VkPipelineMultisampleStateCreateInfo = .{};
    multisample.sType = vk.VK_STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO;
    multisample.rasterizationSamples = render_pass.samples;

    var blend_attachment: vk.VkPipelineColorBlendAttachmentState = .{};
    blend_attachment.blendEnable = vk.VK_TRUE;
    blend_attachment.srcColorBlendFactor = vk.VK_BLEND_FACTOR_SRC_ALPHA;
    blend_attachment.dstColorBlendFactor = vk.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA;
    blend_attachment.colorBlendOp = vk.VK_BLEND_OP_ADD;
    blend_attachment.srcAlphaBlendFactor = vk.VK_BLEND_FACTOR_SRC_ALPHA;
    blend_attachment.dstAlphaBlendFactor = vk.VK_BLEND_FACTOR_ONE_MINUS_SRC_ALPHA;
    blend_attachment.alphaBlendOp = vk.VK_BLEND_OP_ADD;
    blend_attachment.colorWriteMask = vk.VK_COLOR_COMPONENT_R_BIT |
        vk.VK_COLOR_COMPONENT_G_BIT |
        vk.VK_COLOR_COMPONENT_B_BIT |
        vk.VK_COLOR_COMPONENT_A_BIT;
    var blend: vk.VkPipelineColorBlendStateCreateInfo = .{};
    blend.sType = vk.VK_STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO;
    blend.attachmentCount = 1;
    blend.pAttachments = &blend_attachment;

    var info: vk.VkGraphicsPipelineCreateInfo = .{};
    info.sType = vk.VK_STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO;
    info.stageCount = stages.len;
    info.pStages = &stages;
    info.pVertexInputState = &vertex_input;
    info.pInputAssemblyState = &assembly;
    info.pViewportState = &viewport;
    info.pRasterizationState = &raster;
    info.pMultisampleState = &multisample;
    info.pColorBlendState = &blend;
    info.pDynamicState = &dynamic;
    info.layout = layout;
    info.renderPass = render_pass.handle;

    var pipeline: vk.VkPipeline = null;
    if (vk.vkCreateGraphicsPipelines(dev.handle, null, 1, &info, null, &pipeline) != vk.VK_SUCCESS)
        return error.VkPipelineCreationFailed;
    return pipeline.?;
}
