const std = @import("std");
const parent = @import("../build.zig");

const RendererBackend = parent.RendererBackend;

/// Windowing and input. Names are pkg-config's: libdecor's headers sit in a
/// versioned folder that only pkg-config knows.
pub const platform_libs = [_][]const u8{
    "wayland-client", // the connection to the desktop
    "wayland-cursor", // the mouse arrow
    "libdecor-0", // title bars
    "xkbcommon", // keyboard layouts -> typed text
};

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
            for (platform_libs) |lib| module.linkSystemLibrary(lib, .{});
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
