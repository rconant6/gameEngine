const std = @import("std");
const macos = @import("build/macos.zig");
const linux = @import("build/linux.zig");
const windows = @import("build/windows.zig");
const tests = @import("build/tests.zig");
const fuzz = @import("build/fuzz.zig");

pub const RendererBackend = enum { metal, vulkan, opengl };

/// Tool modules, used as indices into the modules array.
/// NOTE: must be the same order in module_defs
pub const M = enum(u8) {
    math,
    debug,
    scene_format,
    renderer,
    assets,
    platform,
    ecs,
    action,
    component_registry,
    collider_shape_registry,
    registry,
    scene,
    ui,
    game_state,
    systems,
    app,
    engine,
    zxl,
    build_options,
    triangulation,
    shapes,
    memory,
    visual,
    color,
};

/// Module definition: source file path + dependencies (by enum).
const ModuleDef = struct {
    name: []const u8,
    path: ?[]const u8, // null for generated modules (build_options)
    deps: []const DepEntry,
};

const DepEntry = struct { []const u8, M };

/// Module graph. Debug is auto-injected into every source module except the leaves (see isLeaf).
const module_defs = [_]ModuleDef{
    // Foundation
    .{ .name = "math", .path = "src/math/math.zig", .deps = &.{} },
    .{
        .name = "debug",
        .path = "src/debug/debug.zig",
        .deps = &.{
            .{ "renderer", .renderer }, .{ "math", .math }, .{ "assets", .assets },
        },
    },
    // Scene-format
    // The engine still loads the old bracketed grammar. The new one lives in
    // src/scene-format and only the LSP uses it. To cut over: point this path at
    // it and delete src/scene-format-v1.
    .{ .name = "scene-format", .path = "src/scene-format-v1/lib.zig", .deps = &.{} },
    // Rendering
    .{
        .name = "renderer",
        .path = "src/renderer/renderer.zig",
        .deps = &.{
            .{ "math", .math },                   .{ "visual", .visual },
            .{ "build_options", .build_options }, .{ "assets", .assets },
        },
    },
    // Assets
    .{
        .name = "assets",
        .path = "src/assets/assets.zig",
        .deps = &.{
            .{ "math", .math }, .{ "renderer", .renderer },
            .{ "zxl", .zxl },   .{ "memory", .memory },
        },
    },
    // Platform
    .{
        .name = "platform",
        .path = "src/platform/platform.zig",
        .deps = &.{
            .{ "math", .math },
        },
    },
    // ECS
    .{
        .name = "ecs",
        .path = "src/ecs/ecs.zig",
        .deps = &.{
            .{ "math", .math },     .{ "visual", .visual },
            .{ "action", .action }, .{ "registry", .registry },
            .{ "scene", .scene },
        },
    },
    // Action
    .{ .name = "action", .path = "src/action/Action.zig", .deps = &.{
        .{ "math", .math },             .{ "platform", .platform },
        .{ "ecs", .ecs },               .{ "scene-format", .scene_format },
        .{ "game_state", .game_state }, .{ "memory", .memory },
    } },
    // Registry
    .{
        .name = "component_registry",
        .path = "src/registry/component_registry.zig",
        .deps = &.{
            .{ "ecs", .ecs },
        },
    },
    // Collider
    .{
        .name = "collider_shape_registry",
        .path = "src/registry/collider_shape_registry.zig",
        .deps = &.{
            .{ "ecs", .ecs },
        },
    },
    // Registry
    .{
        .name = "registry",
        .path = "src/registry/registry.zig",
        .deps = &.{
            .{ "ecs", .ecs }, .{ "visual", .visual },
        },
    },
    // Scene
    .{
        .name = "scene",
        .path = "src/scene/scene.zig",
        .deps = &.{
            .{ "scene-format", .scene_format }, .{ "math", .math },
            .{ "ecs", .ecs },                   .{ "assets", .assets },
            .{ "renderer", .renderer },         .{ "platform", .platform },
            .{ "action", .action },             .{ "visual", .visual },
        },
    },
    // UI
    .{
        .name = "ui",
        .path = "src/ui/ui.zig",
        .deps = &.{
            .{ "math", .math }, .{ "renderer", .renderer }, .{ "assets", .assets },
        },
    },
    // GameState
    .{
        .name = "game_state",
        .path = "src/gameState/state.zig",
        .deps = &.{
            .{ "math", .math }, .{ "memory", .memory },
        },
    },
    // Systems
    .{
        .name = "systems",
        .path = "src/systems/Systems.zig",
        .deps = &.{
            .{ "math", .math },             .{ "ecs", .ecs },
            .{ "visual", .visual },         .{ "renderer", .renderer },
            .{ "assets", .assets },         .{ "action", .action },
            .{ "game_state", .game_state },
        },
    },
    // App (window + renderer + input shell — used by tools and engine)
    .{
        .name = "app",
        .path = "src/app/app.zig",
        .deps = &.{
            .{ "platform", .platform }, .{ "renderer", .renderer },
            .{ "math", .math },         .{ "memory", .memory },
        },
    },
    // Engine (game runtime — sits on top of app)
    .{
        .name = "engine",
        .path = "src/Engine.zig",
        .deps = &.{
            .{ "app", .app },                     .{ "math", .math },
            .{ "platform", .platform },           .{ "renderer", .renderer },
            .{ "build_options", .build_options }, .{ "assets", .assets },
            .{ "ecs", .ecs },                     .{ "action", .action },
            .{ "scene", .scene },                 .{ "systems", .systems },
            .{ "game_state", .game_state },       .{ "memory", .memory },
        },
    },
    // ZXL
    .{
        .name = "zxl",
        .path = "src/zxl/zxl.zig",
        .deps = &.{
            .{ "visual", .visual },
        },
    },
    // Generated (no source file)
    .{ .name = "build_options", .path = null, .deps = &.{} },
    // Triangulation (leaf: math only)
    .{
        .name = "triangulation",
        .path = "src/visual/triangulation.zig",
        .deps = &.{
            .{ "math", .math },
        },
    },
    // Shapes (near-leaf: math + triangulation)
    .{
        .name = "shapes",
        .path = "src/visual/shapes.zig",
        .deps = &.{
            .{ "math", .math }, .{ "triangulation", .triangulation },
        },
    },
    // Memory (leaf: std only — the allocator-lifetime taxonomy)
    .{ .name = "memory", .path = "src/memory/memory.zig", .deps = &.{} },
    // Visual (leaf vocabulary: math and color ONLY — exempt from debug auto-injection
    // below, since `debug` imports `renderer` and would re-form the cycle)
    .{
        .name = "visual",
        .path = "src/visual/visual.zig",
        .deps = &.{
            .{ "math", .math },     .{ "triangulation", .triangulation },
            .{ "shapes", .shapes }, .{ "color", .color },
        },
    },
    // Color (leaf: std only — vendored, see vendor/color/VENDORED.md)
    .{ .name = "color", .path = "vendor/color/src/color.zig", .deps = &.{} },
};

/// Vocabulary modules that never get `debug` injected. `debug` imports `renderer`,
/// so injecting it here would re-form the ecs -> renderer -> registry cycle, and
/// anything importing only `visual` would link the whole platform layer.
fn isLeaf(id: M) bool {
    return switch (id) {
        .math, .triangulation, .shapes, .memory, .visual, .color => true,
        else => false,
    };
}

/// Resolved module pointers, indexed by M enum.
pub const Modules = [std.enums.directEnumArrayLen(M, 0)]*std.Build.Module;

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const renderer_backend = b.option(
        RendererBackend,
        "renderer",
        "Graphics backend (default: platform optimal)",
    );
    const enable_validation = b.option(
        bool,
        "validation",
        "Enable validation layers (default: debug builds)",
    ) orelse (optimize == .debug);

    const selected_renderer = renderer_backend orelse defaultRendererForTarget(target.result.os.tag);

    // Build options (generated module)
    const renderer_options = b.addOptions();
    renderer_options.addOption(RendererBackend, "backend", selected_renderer);
    renderer_options.addOption(bool, "enable_validation", enable_validation);
    const build_options_module = renderer_options.createModule();

    // Platform-specific library (Swift on macOS, null elsewhere)
    const swift_lib = macos.buildSwiftLibrary(b, target, optimize, selected_renderer);

    // ========================================
    // Create all modules + wire dependencies
    // ========================================
    var modules: Modules = undefined;

    // Create all modules from definitions
    inline for (module_defs, 0..) |def, i| {
        if (def.path) |path| {
            modules[i] = b.addModule(def.name, .{
                .root_source_file = b.path(path),
                .target = target,
                .optimize = optimize,
            });
        } else {
            // Generated module (build_options)
            modules[i] = build_options_module;
        }
    }

    // Wire dependencies (debug is auto-injected into every source module that isn't a leaf)
    inline for (module_defs, 0..) |def, i| {
        for (def.deps) |dep| {
            modules[i].addImport(dep[0], modules[@backingInt(dep[1])]);
        }
        const id: M = @fromBackingInt(@intCast(i));
        if (def.path != null and id != .debug and !isLeaf(id)) {
            modules[i].addImport("debug", modules[@backingInt(M.debug)]);
        }
    }

    // Platform-specific: include path for Swift bridge header
    modules[@backingInt(M.platform)].addIncludePath(b.path("src/platform/macos/swift/include"));
    // Platform-specific: include path for linux files
    if (target.result.os.tag == .linux) {
        modules[@backingInt(M.platform)].addCSourceFile(.{
            .file = b.path("src/platform/linux/xdg-shell-private.c"),
            .flags = &.{},
        });
        modules[@backingInt(M.platform)].addCSourceFile(.{
            .file = b.path("src/platform/linux/linux-dmabuf-v1-private.c"),
            .flags = &.{},
        });
    }

    // C headers, translated to Zig modules
    switch (target.result.os.tag) {
        .macos => {
            const bridge = addCHeader(b, target, optimize, "src/platform/macos/swift/include/macos_bridge.h");
            modules[@backingInt(M.platform)].addImport("macos_bridge", bridge.createModule());
        },
        .linux => {
            const wayland = addCHeader(b, target, optimize, "src/platform/linux/wayland_c.h");
            // The module's include paths don't reach the translate step.
            wayland.addIncludePath(b.path("src/platform/linux"));
            modules[@backingInt(M.platform)].addImport("wayland_c", wayland.createModule());

            if (selected_renderer == .vulkan) {
                const vulkan = addCHeader(b, target, optimize, "src/renderer/gpu/vulkan/vulkan_c.h");
                modules[@backingInt(M.renderer)].addImport("vulkan_c", vulkan.createModule());
                linux.addShaders(b, modules[@backingInt(M.renderer)]);
            }
        },
        else => {},
    }

    // Platform linking on modules that need native frameworks
    configurePlatformModule(b, modules[@backingInt(M.platform)], target, selected_renderer);
    configurePlatformModule(b, modules[@backingInt(M.renderer)], target, selected_renderer);

    // Convenience aliases
    const m = struct {
        fn get(mods: *const Modules, id: M) *std.Build.Module {
            return mods[@backingInt(id)];
        }
    };

    // ========================================
    // Engine library
    // ========================================
    const engine_lib = b.addLibrary(.{
        .name = "game-engine",
        .root_module = m.get(&modules, .engine),
    });
    b.installArtifact(engine_lib);

    // Common tool imports (app + extras)
    const tool_extra_deps = [_]M{
        .app,
        .platform,
        .renderer,
        .math,
        .debug,
        .assets,
        .ui,
        .zxl,
        .scene,
        .scene_format,
        .engine,
        .visual,
        .memory,
    };

    // ========================================
    // ZixelArt
    // ========================================
    const zixelart_module = b.addModule("zixelart", .{
        .root_source_file = b.path("src/tools/zixelart/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    for (tool_extra_deps) |dep| {
        const def = module_defs[@backingInt(dep)];
        zixelart_module.addImport(def.name, m.get(&modules, dep));
    }

    const zixelart_exe = b.addExecutable(.{
        .name = "zixelart",
        .root_module = zixelart_module,
    });
    const install_zixelart = b.addInstallArtifact(zixelart_exe, .{});
    const run_zixelart = b.addRunArtifact(zixelart_exe);
    run_zixelart.step.dependOn(&install_zixelart.step);
    run_zixelart.setCwd(b.path("zig-out/bin"));
    b.step("zixelart", "Run the Pixel Art Editor").dependOn(&run_zixelart.step);

    // ========================================
    // SceneEditor
    // ========================================
    const scene_editor_module = b.addModule("scene_editor", .{
        .root_source_file = b.path("src/tools/editor/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    for (tool_extra_deps) |dep| {
        const def = module_defs[@backingInt(dep)];
        scene_editor_module.addImport(def.name, m.get(&modules, dep));
    }

    const scene_editor_exe = b.addExecutable(.{
        .name = "sceneEdit",
        .root_module = scene_editor_module,
    });
    const install_scene_editor = b.addInstallArtifact(scene_editor_exe, .{});
    const run_scene_edit = b.addRunArtifact(scene_editor_exe);
    run_scene_edit.step.dependOn(&install_scene_editor.step);
    run_scene_edit.setCwd(b.path("zig-out/bin"));
    b.step("sceneEdit", "Run the Scene File Editor").dependOn(&run_scene_edit.step);

    // ========================================
    // UI Playground
    // ========================================
    const ui_playground_module = b.addModule("ui_playground", .{
        .root_source_file = b.path("src/tools/ui_playground/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    for (tool_extra_deps) |dep| {
        const def = module_defs[@backingInt(dep)];
        ui_playground_module.addImport(def.name, m.get(&modules, dep));
    }

    const ui_playground_exe = b.addExecutable(.{
        .name = "ui-playground",
        .root_module = ui_playground_module,
    });

    const install_ui_playground = b.addInstallArtifact(ui_playground_exe, .{});
    const run_ui_playground = b.addRunArtifact(ui_playground_exe);
    run_ui_playground.step.dependOn(&install_ui_playground.step);
    run_ui_playground.setCwd(b.path("zig-out/bin"));
    b.step("ui", "Run the UI Playground").dependOn(&run_ui_playground.step);

    // ========================================
    // Scene LSP (language server for .scene files)
    // ========================================
    // Pure stdio tool — depends ONLY on the new scene-format (no engine/renderer/
    // platform), which the lsp sources @import as "scene_fmt".
    const scene_lsp_module = b.addModule("scene_lsp", .{
        .root_source_file = b.path("src/lsp/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    scene_lsp_module.addImport("scene_fmt", b.createModule(.{
        .root_source_file = b.path("src/scene-format/lib.zig"),
        .target = target,
        .optimize = optimize,
    }));

    const scene_lsp_exe = b.addExecutable(.{
        .name = "scene-lsp",
        .root_module = scene_lsp_module,
    });
    const install_scene_lsp = b.addInstallArtifact(scene_lsp_exe, .{});
    b.getInstallStep().dependOn(&install_scene_lsp.step);

    const run_scene_lsp = b.addRunArtifact(scene_lsp_exe);
    run_scene_lsp.step.dependOn(&install_scene_lsp.step);
    b.step("lsp", "Run the Scene LSP server over stdio").dependOn(&run_scene_lsp.step);

    // ========================================
    // Player (scene viewer / development runtime)
    // ========================================
    const player_module = b.addModule("player", .{
        .root_source_file = b.path("examples/player/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    player_module.addImport("engine", m.get(&modules, .engine));

    const player_exe = b.addExecutable(.{
        .name = "player",
        .root_module = player_module,
    });

    const install_player_assets = b.addInstallDirectory(.{
        .source_dir = b.path("examples/player/assets"),
        .install_dir = .bin,
        .install_subdir = "assets",
    });
    player_exe.step.dependOn(&install_player_assets.step);
    const install_player = b.addInstallArtifact(player_exe, .{});
    const run_player = b.addRunArtifact(player_exe);
    run_player.step.dependOn(&install_player.step);
    run_player.setCwd(b.path("zig-out/bin"));
    b.step("play", "Run the player").dependOn(&run_player.step);

    // ========================================
    // Pong example
    // ========================================
    const pong_module = b.addModule("pong", .{
        .root_source_file = b.path("examples/pong/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    pong_module.addImport("engine", m.get(&modules, .engine));

    const pong_exe = b.addExecutable(.{
        .name = "pong",
        .root_module = pong_module,
    });

    const install_pong_assets = b.addInstallDirectory(.{
        .source_dir = b.path("examples/pong/assets"),
        .install_dir = .bin,
        .install_subdir = "assets",
    });
    pong_exe.step.dependOn(&install_pong_assets.step);
    const install_pong = b.addInstallArtifact(pong_exe, .{});
    const run_pong = b.addRunArtifact(pong_exe);
    run_pong.step.dependOn(&install_pong.step);
    run_pong.setCwd(b.path("zig-out/bin"));
    b.step("pong", "Run Pong").dependOn(&run_pong.step);

    // ========================================
    // Brickles example
    // ========================================
    const brickles_module = b.addModule("brickles", .{
        .root_source_file = b.path("examples/brickles/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    brickles_module.addImport("engine", m.get(&modules, .engine));

    const brickles_exe = b.addExecutable(.{
        .name = "brickles",
        .root_module = brickles_module,
    });

    const install_brickles_assets = b.addInstallDirectory(.{
        .source_dir = b.path("examples/brickles/assets"),
        .install_dir = .bin,
        .install_subdir = "assets",
    });
    brickles_exe.step.dependOn(&install_brickles_assets.step);
    const install_brickles = b.addInstallArtifact(brickles_exe, .{});
    const run_brickles = b.addRunArtifact(brickles_exe);
    run_brickles.step.dependOn(&install_brickles.step);
    run_brickles.setCwd(b.path("zig-out/bin"));
    b.step("brickles", "Run Brickles").dependOn(&run_brickles.step);

    // ========================================
    // Asteroids example
    // ========================================
    const asteroids_module = b.addModule("asteroids", .{
        .root_source_file = b.path("examples/asteroids/main.zig"),
        .target = target,
        .optimize = optimize,
    });
    asteroids_module.addImport("engine", m.get(&modules, .engine));

    const asteroids_exe = b.addExecutable(.{
        .name = "asteroids",
        .root_module = asteroids_module,
    });

    const install_asteroids_assets = b.addInstallDirectory(.{
        .source_dir = b.path("examples/asteroids/assets"),
        .install_dir = .bin,
        .install_subdir = "assets",
    });
    asteroids_exe.step.dependOn(&install_asteroids_assets.step);
    const install_asteroids = b.addInstallArtifact(asteroids_exe, .{});
    const run_asteroids = b.addRunArtifact(asteroids_exe);
    run_asteroids.step.dependOn(&install_asteroids.step);
    run_asteroids.setCwd(b.path("zig-out/bin"));
    b.step("asteroids", "Run Asteroids").dependOn(&run_asteroids.step);

    // ========================================
    // Build all apps without running any
    // ========================================
    const build_all = b.step("build-all", "Build all apps and tools without running");
    build_all.dependOn(&install_zixelart.step);
    build_all.dependOn(&install_scene_editor.step);
    build_all.dependOn(&install_ui_playground.step);
    build_all.dependOn(&install_player.step);
    build_all.dependOn(&install_pong.step);
    build_all.dependOn(&install_brickles.step);
    build_all.dependOn(&install_asteroids.step);
    build_all.dependOn(&install_scene_lsp.step);

    // ========================================
    // Platform-specific linking (Swift runtime on macOS, xdg_ for linux, no-op elsewhere)
    // ========================================
    linkPlatformLibraries(
        &.{ engine_lib, zixelart_exe, ui_playground_exe, player_exe, scene_editor_exe, pong_exe, brickles_exe, asteroids_exe },
        swift_lib,
        target,
    );

    // ========================================
    // Clean
    // ========================================
    const clean_step = b.step("clean", "Remove all build artifacts");
    clean_step.dependOn(&b.addSystemCommand(&.{ "rm", "-rf", "zig-out" }).step);
    clean_step.dependOn(&b.addSystemCommand(&.{ "rm", "-rf", ".zig-cache" }).step);

    // ========================================
    // Tests
    // ========================================
    const test_step = b.step("test", "Run all tests");
    const platform_step: ?*std.Build.Step = if (swift_lib) |sl| sl.swift_step else null;
    tests.addAllTests(b, target, optimize, &modules, engine_lib, test_step, platform_step);

    // ========================================
    // Fuzz steps (opt-in, not part of `zig build test`)
    // Run: zig build fuzz-lexer --fuzz
    //      zig build fuzz-parser --fuzz
    //      zig build fuzz-font --fuzz
    //      zig build fuzz-math --fuzz
    // ========================================
    fuzz.addFuzzSteps(b, target, optimize);
}

// ========================================
// Platform helpers
// ========================================

/// Translate a C header to Zig. Returns the step so callers can add include paths.
fn addCHeader(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.Optimize,
    header: []const u8,
) *std.Build.Step.TranslateC {
    return b.addTranslateC(.{
        .root_source_file = b.path(header),
        .target = target,
        .optimize = optimize,
    });
}

fn defaultRendererForTarget(os_tag: std.Target.Os.Tag) RendererBackend {
    return switch (os_tag) {
        .macos => .metal,
        .windows => .vulkan,
        .linux => .vulkan,
        else => .opengl,
    };
}

/// Link platform libraries onto all executables (Swift runtime on macOS, no-op elsewhere).
fn linkPlatformLibraries(
    artifacts: []const *std.Build.Step.Compile,
    swift_lib: ?macos.SwiftBuildResult,
    target: std.Build.ResolvedTarget,
) void {
    switch (target.result.os.tag) {
        .macos => for (artifacts) |artifact| {
            macos.linkSwiftLibrary(artifact, swift_lib, target);
        },
        .linux => for (artifacts) |artifact| {
            artifact.root_module.linkSystemLibrary("vulkan", .{});
            artifact.root_module.linkSystemLibrary("wayland-client", .{});
        },
        else => {},
    }
}

/// Link platform-specific native libraries onto a module.
fn configurePlatformModule(
    b: *std.Build,
    module: *std.Build.Module,
    target: std.Build.ResolvedTarget,
    renderer: RendererBackend,
) void {
    switch (target.result.os.tag) {
        .macos => macos.configureModule(b, module, target, renderer),
        .linux => linux.configureModule(b, module, renderer),
        .windows => windows.configureModule(module, renderer),
        else => @panic("Unsupported operating system"),
    }
}
