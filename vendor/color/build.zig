const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const color = b.addModule("color", .{
        .root_source_file = b.path("src/color.zig"),
        .target = target,
        .optimize = optimize,
    });

    const color_test = b.createModule(.{
        .root_source_file = b.path("src/color_test.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "color", .module = color },
        },
    });

    const test_step = b.step("test", "Run all tests");
    for ([_]*std.Build.Module{ color, color_test }) |m| {
        test_step.dependOn(&b.addRunArtifact(
            b.addTest(.{ .root_module = m }),
        ).step);
    }
}
