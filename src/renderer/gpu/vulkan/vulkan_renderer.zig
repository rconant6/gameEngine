//! Vulkan backend. Same design as MetalRenderer: every Renderable is tessellated
//! into one indexed batch, then the batch is sorted, merged and drawn in endFrame.
const std = @import("std");
const Allocator = std.mem.Allocator;
const vk = @import("c_bridge.zig").c;
const myvk = @import("types.zig");
const frames_in_flight = myvk.frames_in_flight;
const Vertex = myvk.vertex.Vertex;
const Batch = @import("../../batch.zig").IndexedBatch;
const tess = @import("../../tess.zig");
const ClipMap = tess.ClipMap;
const LocalXform = tess.LocalXform;
const RenderConfig = @import("../../context.zig").RendererConfig;
const visual = @import("visual");
const Color = visual.Color;
const Colors = visual.Colors;
const PixelFormat = visual.PixelFormat;
const Renderable = visual.Renderable;
const Transform = visual.Transform;
const log = @import("debug").log;

const Self = @This();

pub const Device = myvk.Device;
pub const Texture = myvk.Texture;

const vertex_bytes = 2 * 1024 * 1024;
const index_bytes = 2 * 1024 * 1024;
const xform_bytes = 1024 * 1024;

/// How long to wait for a swapchain image. A hidden window may never get one, so
/// give up and let the app handle events rather than hang.
const acquire_timeout_ns = 100 * std.time.ns_per_ms;

const DrawKey = struct {
    space: visual.CoordinateSpace,
    tex: *Texture,
    is_sdf: bool,

    pub fn eql(a: DrawKey, b: DrawKey) bool {
        return a.space == b.space and a.tex == b.tex and a.is_sdf == b.is_sdf;
    }
};

/// Buffers the CPU fills while the GPU may still be reading another frame's.
const FrameBuffers = struct {
    vertices: myvk.Buffer,
    indices: myvk.Buffer,
    xforms: myvk.Buffer,
    xform_set: vk.VkDescriptorSet,
};

persistent: Allocator,
instance: myvk.Instance,
surface: myvk.Surface,
gpu: myvk.PhysicalDevice,
dev: Device,
render_pass: myvk.RenderPass,
target: ?myvk.RenderTarget, // null only after a failed rebuild; the next frame retries
descriptors: myvk.Descriptors,
pipelines: myvk.Pipelines,
cmd: myvk.CommandPool,
syncs: [frames_in_flight]myvk.FrameSync,
frames: [frames_in_flight]FrameBuffers,
current_frame: u32 = 0,

batch: Batch(Vertex, DrawKey),
xforms: std.ArrayList(LocalXform) = .empty,
clip_world: ClipMap = .{},
clip_screen: ClipMap = .{},
submission_seq: u32 = 0,

textures: std.ArrayList(*Texture) = .empty,
white_texture: *Texture,

width: u32, // wanted swapchain size, in physical pixels
height: u32,
vsync: bool,
target_stale: bool = false,
clear_color: Color = Colors.MAGENTA,
frame_number: u64 = 0,

pub fn init(persistent: Allocator, _: std.Io, config: RenderConfig) !Self {
    const native_handle = config.native_handle orelse return error.MissingNativeHandle;
    const handles: *const myvk.Surface.WaylandHandles = @ptrCast(@alignCast(native_handle));

    const instance = try myvk.Instance.init();
    const surface = try myvk.Surface.init(instance.handle, native_handle);
    const gpu = try myvk.PhysicalDevice.init(
        persistent,
        instance.handle,
        surface.handle,
        handles.drm_device,
    );
    const dev = try Device.init(&gpu);

    // The pass needs the surface's format, and the target needs the pass.
    const swapchain = try myvk.Swapchain.init(
        persistent,
        dev,
        gpu,
        surface,
        config.width,
        config.height,
        config.vsync,
    );
    const render_pass = try myvk.RenderPass.init(dev, swapchain.format);
    const target = try myvk.RenderTarget.init(persistent, dev, gpu, render_pass, swapchain);

    const descriptors = try myvk.Descriptors.init(dev);
    const pipelines = try myvk.Pipelines.init(dev, render_pass, descriptors, @sizeOf(ClipMap));

    var frames: [frames_in_flight]FrameBuffers = undefined;
    for (&frames) |*frame| {
        const xforms = try myvk.Buffer.init(dev, gpu, xform_bytes, vk.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT);
        frame.* = .{
            .vertices = try .init(dev, gpu, vertex_bytes, vk.VK_BUFFER_USAGE_VERTEX_BUFFER_BIT),
            .indices = try .init(dev, gpu, index_bytes, vk.VK_BUFFER_USAGE_INDEX_BUFFER_BIT),
            .xforms = xforms,
            .xform_set = try descriptors.allocXforms(dev, xforms),
        };
    }

    var self: Self = .{
        .persistent = persistent,
        .instance = instance,
        .surface = surface,
        .gpu = gpu,
        .dev = dev,
        .render_pass = render_pass,
        .target = target,
        .descriptors = descriptors,
        .pipelines = pipelines,
        .cmd = try myvk.CommandPool.init(dev, gpu),
        .syncs = try myvk.Sync.init(dev),
        .frames = frames,
        .batch = .init(persistent),
        .white_texture = undefined,
        .width = config.width,
        .height = config.height,
        .vsync = config.vsync,
    };
    self.white_texture = try self.createTexture(1, 1, .rgba8);
    self.uploadTextureData(self.white_texture, 1, 1, &[_]u8{ 255, 255, 255, 255 }, 4);
    return self;
}

pub fn deinit(self: *Self) void {
    _ = vk.vkDeviceWaitIdle(self.dev.handle);

    self.batch.deinit();
    self.xforms.deinit(self.persistent);
    for (self.textures.items) |texture| {
        texture.deinit(self.dev);
        self.persistent.destroy(texture);
    }
    self.textures.deinit(self.persistent);

    for (self.frames) |frame| {
        frame.vertices.deinit(self.dev);
        frame.indices.deinit(self.dev);
        frame.xforms.deinit(self.dev);
    }
    myvk.Sync.deinit(self.syncs, self.dev);
    self.cmd.deinit(self.dev);
    self.pipelines.deinit(self.dev);
    self.descriptors.deinit(self.dev);
    if (self.target) |*target| target.deinit(self.dev);
    self.render_pass.deinit(self.dev);
    self.dev.deinit();
    self.gpu.deinit();
    self.surface.deinit(self.instance.handle);
    self.instance.deinit();
}

/// New size in physical pixels. The swapchain is rebuilt before the next frame.
pub fn resize(self: *Self, width: u32, height: u32) !void {
    if (width == self.width and height == self.height) return;
    self.width = width;
    self.height = height;
    self.target_stale = true;
}

fn rebuildTarget(self: *Self) !void {
    _ = vk.vkDeviceWaitIdle(self.dev.handle);
    if (self.target) |*old| old.deinit(self.dev);
    self.target = null;
    const swapchain = try myvk.Swapchain.init(
        self.persistent,
        self.dev,
        self.gpu,
        self.surface,
        self.width,
        self.height,
        self.vsync,
    );
    self.target = try myvk.RenderTarget.init(
        self.persistent,
        self.dev,
        self.gpu,
        self.render_pass,
        swapchain,
    );
    self.target_stale = false;
}

pub fn clear(_: Self) void {
    // The render pass clears.
}

pub fn setClearColor(self: *Self, color: Color) void {
    self.clear_color = color;
}

pub fn createTexture(self: *Self, width: u32, height: u32, format: PixelFormat) !*Texture {
    const vk_format: vk.VkFormat, const bytes_per_pixel: u32 = switch (format) {
        .r8 => .{ vk.VK_FORMAT_R8_UNORM, 1 },
        .rgba8 => .{ vk.VK_FORMAT_R8G8B8A8_UNORM, 4 },
        .bgra8_srgb => .{ vk.VK_FORMAT_B8G8R8A8_SRGB, 4 },
    };
    const texture = try self.persistent.create(Texture);
    errdefer self.persistent.destroy(texture);
    texture.* = try .init(self.dev, self.gpu, self.descriptors, width, height, vk_format, bytes_per_pixel);
    errdefer texture.deinit(self.dev);
    try self.textures.append(self.persistent, texture);
    return texture;
}

pub fn uploadTextureData(
    self: *Self,
    texture: *Texture,
    width: u32,
    height: u32,
    data: [*]const u8,
    bytes_per_row: u32,
) void {
    texture.upload(self.dev, self.gpu, self.cmd, width, height, data, bytes_per_row) catch |err| {
        log.err(.renderer, "Texture upload failed: {any}", .{err});
    };
}

// Sprites go through render() as a textured Renderable, as on Metal.
pub fn drawTextureQuad(
    _: *Self,
    _: *Texture,
    _: f32,
    _: f32,
    _: [2]f32,
    _: ?Transform,
    _: anytype,
    _: bool,
    _: bool,
    _: Color,
) void {}

pub fn render(self: *Self, r: Renderable, ctx: anytype) void {
    self.queue(r, ctx) catch |err| {
        log.err(.renderer, "Failed to queue {t}: {any}", .{ r.shape, err });
    };
}

fn queue(self: *Self, r: Renderable, ctx: anytype) !void {
    // Slot 0 is the shared identity transform.
    const xform_index: u16 = if (r.transform == null) 0 else blk: {
        const index: u16 = @intCast(self.xforms.items.len);
        try self.xforms.append(self.persistent, .from(r.transform));
        break :blk index;
    };

    const px_per_unit: f32 = switch (r.space) {
        .screen => blk: {
            self.clip_screen = .fromScreen(ctx);
            break :blk 1.0;
        },
        .world => blk: {
            self.clip_world = .fromWorld(ctx);
            break :blk @as(f32, @floatFromInt(ctx.height)) / (2.0 * ctx.ortho_size);
        },
    };

    const index_start = self.batch.indexMark();
    try tess.tessellate(
        Vertex,
        DrawKey,
        &self.batch,
        myvk.vertex.make,
        r.shape,
        r.uv,
        xform_index,
        r.style,
        r.style.stroke_width / 2.0 / px_per_unit,
        px_per_unit,
    );

    const layer: u64 = @as(u64, @bitCast(@as(i64, r.layer))) << 32;
    try self.batch.pushIndexed(
        .{
            .space = r.space,
            .tex = if (r.texture) |t| @ptrCast(@alignCast(t)) else self.white_texture,
            .is_sdf = r.sdf,
        },
        layer | self.submission_seq,
        index_start,
        self.batch.indexMark() - index_start,
    );
    self.submission_seq += 1;
}

pub fn beginFrame(self: *Self) !void {
    self.batch.clear();
    self.xforms.clearRetainingCapacity();
    try self.xforms.append(self.persistent, .identity);
    self.submission_seq = 0;
    self.frame_number += 1;
}

/// All GPU work happens here, so a frame that can't be shown is simply skipped.
pub fn endFrame(self: *Self) !void {
    if (self.width == 0 or self.height == 0) return;
    if (self.target_stale) try self.rebuildTarget();
    const target = &self.target.?;

    const sync = self.syncs[self.current_frame];
    _ = vk.vkWaitForFences(self.dev.handle, 1, &sync.in_flight, vk.VK_TRUE, std.math.maxInt(u64));

    var image: u32 = 0;
    switch (vk.vkAcquireNextImageKHR(
        self.dev.handle,
        target.swapchain.handle,
        acquire_timeout_ns,
        sync.image_available,
        null,
        &image,
    )) {
        vk.VK_SUCCESS => {},
        // Still presentable, and its semaphore is signaled: draw, then rebuild.
        vk.VK_SUBOPTIMAL_KHR => self.target_stale = true,
        vk.VK_ERROR_OUT_OF_DATE_KHR => {
            self.target_stale = true;
            return;
        },
        vk.VK_TIMEOUT, vk.VK_NOT_READY => return,
        else => return error.FailedToAcquireImage,
    }

    const cmd = self.cmd.buffers[self.current_frame];
    try self.record(cmd, target.framebuffers[image], target.swapchain.extent);

    // Reset only right before the submit, or the next wait would never return.
    _ = vk.vkResetFences(self.dev.handle, 1, &sync.in_flight);

    const wait_stage: vk.VkPipelineStageFlags = vk.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    var submit_info: vk.VkSubmitInfo = .{};
    submit_info.sType = vk.VK_STRUCTURE_TYPE_SUBMIT_INFO;
    submit_info.waitSemaphoreCount = 1;
    submit_info.pWaitSemaphores = &sync.image_available;
    submit_info.pWaitDstStageMask = &wait_stage;
    submit_info.commandBufferCount = 1;
    submit_info.pCommandBuffers = &cmd;
    submit_info.signalSemaphoreCount = 1;
    submit_info.pSignalSemaphores = &target.render_finished[image];
    if (vk.vkQueueSubmit(self.dev.graphics_queue, 1, &submit_info, sync.in_flight) != vk.VK_SUCCESS)
        return error.FailedToSubmit;

    var present_info: vk.VkPresentInfoKHR = .{};
    present_info.sType = vk.VK_STRUCTURE_TYPE_PRESENT_INFO_KHR;
    present_info.waitSemaphoreCount = 1;
    present_info.pWaitSemaphores = &target.render_finished[image];
    present_info.swapchainCount = 1;
    present_info.pSwapchains = &target.swapchain.handle;
    present_info.pImageIndices = &image;
    switch (vk.vkQueuePresentKHR(self.dev.present_queue, &present_info)) {
        vk.VK_SUCCESS => {},
        vk.VK_SUBOPTIMAL_KHR, vk.VK_ERROR_OUT_OF_DATE_KHR => self.target_stale = true,
        else => return error.FailedToPresent,
    }

    self.current_frame = (self.current_frame + 1) % frames_in_flight;
}

fn record(
    self: *Self,
    cmd: vk.VkCommandBuffer,
    framebuffer: vk.VkFramebuffer,
    extent: vk.VkExtent2D,
) !void {
    _ = vk.vkResetCommandBuffer(cmd, 0);
    var begin_info: vk.VkCommandBufferBeginInfo = .{};
    begin_info.sType = vk.VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
    begin_info.flags = vk.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    if (vk.vkBeginCommandBuffer(cmd, &begin_info) != vk.VK_SUCCESS)
        return error.UnableToBeginCommandBuffer;

    // LINEAR, like the vertices: the sRGB target encodes on write.
    const clear_value: vk.VkClearValue = .{ .color = .{ .float32 = self.clear_color.lin } };
    var pass_info: vk.VkRenderPassBeginInfo = .{};
    pass_info.sType = vk.VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO;
    pass_info.renderPass = self.render_pass.handle;
    pass_info.framebuffer = framebuffer;
    pass_info.renderArea.extent = extent;
    pass_info.clearValueCount = 1;
    pass_info.pClearValues = &clear_value;
    vk.vkCmdBeginRenderPass(cmd, &pass_info, vk.VK_SUBPASS_CONTENTS_INLINE);
    self.drawBatch(cmd, extent);
    vk.vkCmdEndRenderPass(cmd);

    if (vk.vkEndCommandBuffer(cmd) != vk.VK_SUCCESS)
        return error.UnableToEndCommandBuffer;
}

fn drawBatch(self: *Self, cmd: vk.VkCommandBuffer, extent: vk.VkExtent2D) void {
    if (self.batch.vertices.items.len == 0) return;

    const frame = &self.frames[self.current_frame];
    _ = frame.vertices.write(Vertex, self.batch.vertices.items, "vertex");
    _ = frame.xforms.write(LocalXform, self.xforms.items, "xform");
    const index_count = frame.indices.write(u32, self.batch.indices.items, "index");

    self.batch.sortCalls();
    self.batch.mergeAdjacent();

    if (self.frame_number % 60 == 0)
        log.info(.renderer, "draw_calls={d} verts={d} idxs={d}", .{
            self.batch.draw_calls.items.len,
            self.batch.vertices.items.len,
            self.batch.indices.items.len,
        });

    // Vulkan's clip space is y-down. A viewport of negative height starting at
    // the bottom flips it, so ClipMap stays the same on every backend.
    const w: f32 = @floatFromInt(extent.width);
    const h: f32 = @floatFromInt(extent.height);
    vk.vkCmdSetViewport(cmd, 0, 1, &vk.VkViewport{
        .x = 0,
        .y = h,
        .width = w,
        .height = -h,
        .minDepth = 0,
        .maxDepth = 1,
    });
    vk.vkCmdSetScissor(cmd, 0, 1, &vk.VkRect2D{ .offset = .{ .x = 0, .y = 0 }, .extent = extent });

    const offset: vk.VkDeviceSize = 0;
    vk.vkCmdBindVertexBuffers(cmd, 0, 1, @ptrCast(&frame.vertices.handle), &offset);
    vk.vkCmdBindIndexBuffer(cmd, frame.indices.handle, 0, vk.VK_INDEX_TYPE_UINT32);
    self.bindSet(cmd, 0, &frame.xform_set);

    var bound: ?DrawKey = null;
    for (self.batch.draw_calls.items) |call| {
        if (call.index_start + call.index_count > index_count) break;
        const key = call.key;

        if (bound == null or bound.?.space != key.space) {
            const map = if (key.space == .screen) &self.clip_screen else &self.clip_world;
            vk.vkCmdPushConstants(
                cmd,
                self.pipelines.layout,
                vk.VK_SHADER_STAGE_VERTEX_BIT,
                0,
                @sizeOf(ClipMap),
                map,
            );
        }
        if (bound == null or bound.?.tex != key.tex)
            self.bindSet(cmd, 1, &key.tex.set);
        if (bound == null or bound.?.is_sdf != key.is_sdf) {
            const pipeline = if (key.is_sdf) self.pipelines.sdf else self.pipelines.shape;
            vk.vkCmdBindPipeline(cmd, vk.VK_PIPELINE_BIND_POINT_GRAPHICS, pipeline);
        }
        bound = key;

        vk.vkCmdDrawIndexed(cmd, call.index_count, 1, call.index_start, 0, 0);
    }
}

fn bindSet(self: *Self, cmd: vk.VkCommandBuffer, index: u32, set: *const vk.VkDescriptorSet) void {
    vk.vkCmdBindDescriptorSets(
        cmd,
        vk.VK_PIPELINE_BIND_POINT_GRAPHICS,
        self.pipelines.layout,
        index,
        1,
        set,
        0,
        null,
    );
}
