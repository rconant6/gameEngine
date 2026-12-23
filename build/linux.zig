const std = @import("std");
const parent = @import("../build.zig");

const RendererBackend = parent.RendererBackend;

/// Link Linux-specific libraries onto a module.
pub fn configureModule(
    b: *std.Build,
    module: *std.Build.Module,
    renderer: RendererBackend,
) void {
    module.link_libc = true;
    module.addIncludePath(b.path("src/platform/linux"));
    switch (renderer) {
        .vulkan => {
            module.linkSystemLibrary("vulkan", .{});
            module.linkSystemLibrary("wayland-client", .{});
        },
        .opengl => @panic("OpenGL is not currently supported on Linux"),
        .metal => @panic("Metal is not available on Linux"),
    }
}

/// Compile the GLSL shaders with glslc and embed the SPIR-V in the renderer
/// module, where Pipelines.zig picks it up with @embedFile.
pub fn addShaders(b: *std.Build, module: *std.Build.Module) void {
    for ([_][]const u8{ "unified.vert", "shape.frag", "sdf.frag" }) |name| {
        const glslc = b.addSystemCommand(&.{ "glslc", "--target-env=vulkan1.1", "-O", "-o" });
        const spv = glslc.addOutputFileArg2(b.fmt("{s}.spv", .{name}), .{});
        glslc.addFileArg2(b.path(b.fmt("src/renderer/gpu/vulkan/shaders/{s}", .{name})), .{});
        module.addAnonymousImport(b.fmt("{s}.spv", .{name}), .{ .root_source_file = spv });
    }
}
