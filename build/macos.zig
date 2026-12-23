const std = @import("std");
const parent = @import("../build.zig");

const RendererBackend = parent.RendererBackend;

/// Link macOS frameworks and Swift runtime libraries onto a module.
pub fn configureModule(
    b: *std.Build,
    module: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    renderer: RendererBackend,
) void {
    const frameworks = [_][]const u8{ "Foundation", "AppKit", "QuartzCore", "CoreGraphics" };
    for (frameworks) |fw| module.linkFramework(fw, .{});

    switch (renderer) {
        .metal => {
            module.linkFramework("Metal", .{});
            module.linkFramework("MetalKit", .{});
        },
        .opengl => module.linkFramework("OpenGL", .{}),
        .vulkan => {
            module.addSystemIncludePath(
                .{ .src_path = .{ .owner = b, .sub_path = "/opt/homebrew/Cellar/molten-vk/1.4.1/libexec/include" } },
            );
            module.linkSystemLibrary("MoltenVK", .{});
        },
    }

    // Swift library paths — discovered dynamically so they survive Xcode/SDK updates
    const sdk_path = std.zig.system.darwin.getSdk(b.allocator, b.graph.io, &target.result) orelse
        @panic("Could not find macOS SDK. Is Xcode or Command Line Tools installed?");
    const sdk_swift = std.fs.path.join(b.allocator, &.{ sdk_path, "usr/lib/swift" }) catch @panic("OOM");
    module.addLibraryPath(.{ .cwd_relative = sdk_swift });
    module.addLibraryPath(.{ .cwd_relative = "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/macosx" });

    // Swift runtime libraries (required by Zig's linker — it doesn't support LC_LINKER_OPTION auto-linking)
    const swift_libs = [_][]const u8{
        "swiftObjectiveC",      "swiftCore",                     "swiftAppKit",
        "swiftCoreFoundation",  "swiftCompatibilityConcurrency", "swiftCompatibility50",
        "swiftCompatibility51", "swiftCompatibility56",          "swiftCompatibilityDynamicReplacements",
        "swift_Concurrency",    "swiftUniformTypeIdentifiers",   "swift_StringProcessing",
        "swiftDispatch",        "swiftCoreGraphics",             "swiftIOKit",
        "swiftXPC",             "swiftDarwin",                   "swiftCoreImage",
        "swiftQuartzCore",      "swiftOSLog",                    "swiftos",
        "swiftsimd",            "swiftSpatial",
    };
    for (swift_libs) |lib| module.linkSystemLibrary(lib, .{});

    // Metal Swift libraries (weak when not using Metal renderer)
    const metal_swift = [_][]const u8{ "swiftMetal", "swiftMetalKit", "swiftModelIO" };
    const link_opt: std.Build.Module.LinkSystemLibraryOptions = if (renderer == .metal) .{} else .{ .weak = true };
    for (metal_swift) |lib| module.linkSystemLibrary(lib, link_opt);
}

/// Result of building the Swift platform library.
pub const SwiftBuildResult = struct {
    swift_step: *std.Build.Step,
    lib_path: std.Build.LazyPath,
    metallib_install: ?*std.Build.Step,
};

/// Build the Swift platform library once. Returns the step and path for linking.
pub fn buildSwiftLibrary(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.Optimize,
    renderer: RendererBackend,
) ?SwiftBuildResult {
    if (target.result.os.tag != .macos) return null;

    const arch = switch (target.result.cpu.arch) {
        .aarch64 => "arm64",
        .x86_64 => "x86_64",
        else => @panic("Unsupported architecture for macOS"),
    };

    const config = if (optimize == .debug) "debug" else "release";
    const scratch = std.Build.LazyPath.cache_root.path(b, b.fmt("swift-build/{s}", .{config}));

    // SwiftPM decides for itself what is stale, so always run it.
    const swift_build = b.addSystemCommand(&.{ "swift", "build", "--package-path" });
    swift_build.addDirectoryArg2(b.path("src/platform/macos"), .{});
    swift_build.addArg("--scratch-path");
    swift_build.addDirectoryArg2(scratch, .{});
    swift_build.addArgs(&.{ "-c", config, "--arch", arch, "-Xswiftc", "-DUSE_METAL" });
    swift_build.has_side_effects = true;

    // The Xcode 27 Swift toolchain emits N_LBRAC (0x32) debug stabs that Zig's
    // Mach-O parser rejects ("unexpected symbol stab type 0x32 as the first
    // entry"). Strip local/debug symbols into a copy and link that instead --
    // a copy, so SPM's own output stays untouched and it doesn't rebuild.
    const strip_lib = b.addSystemCommand(&.{ "xcrun", "strip", "-S", "-x", "-o" });
    const lib_path = strip_lib.addOutputFileArg2("libMacPlatform.a", .{});
    // SPM (Xcode 27+) emits out/Products/<Config>; the `<config>` symlink in the
    // scratch root points at it.
    strip_lib.addFileArg2(scratch.path(b, b.fmt("{s}/libMacPlatform.a", .{config})), .{});
    // Zig can't see that SwiftPM produces strip's input, so order them by hand.
    strip_lib.step.dependOn(&swift_build.step);

    // Metal shaders
    var metallib_install: ?*std.Build.Step = null;
    if (renderer == .metal) {
        const metal_compile = b.addSystemCommand(&.{ "xcrun", "-sdk", "macosx", "metal", "-c" });
        metal_compile.addFileArg2(b.path("src/platform/macos/swift/shaders.metal"), .{});
        metal_compile.addArg("-o");
        const air = metal_compile.addOutputFileArg2("shaders.air", .{});
        const metal_lib = b.addSystemCommand(&.{ "xcrun", "-sdk", "macosx", "metallib" });
        metal_lib.addFileArg2(air, .{});
        metal_lib.addArg("-o");
        const metallib = metal_lib.addOutputFileArg2("default.metallib", .{});
        metallib_install = &b.addInstallFile(metallib, "bin/default.metallib").step;
    }

    return .{
        // Consumers link lib_path, so they must wait on the strip, not just the
        // swift build.
        .swift_step = &strip_lib.step,
        .lib_path = lib_path,
        .metallib_install = metallib_install,
    };
}

/// Link an executable against the shared Swift library (built once).
pub fn linkSwiftLibrary(
    exe: *std.Build.Step.Compile,
    swift_lib: ?SwiftBuildResult,
    target: std.Build.ResolvedTarget,
) void {
    if (target.result.os.tag != .macos) return;
    const sl = swift_lib orelse return;

    // Link the SDK's libc++ rather than "c++", which makes Zig build its own
    // bundled libc++ from source -- that fails against the macOS 27 SDK headers.
    exe.root_module.linkSystemLibrary("c++.1", .{});
    exe.root_module.addObjectFile(sl.lib_path);
    exe.step.dependOn(sl.swift_step);

    if (sl.metallib_install) |metallib_step| {
        exe.step.dependOn(metallib_step);
    }
}
