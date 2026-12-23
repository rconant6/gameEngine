const std = @import("std");
const root = @import("../build.zig");

const M = root.M;
const Modules = root.Modules;

const Import = struct { []const u8, *std.Build.Module };
const AnonImport = struct { []const u8, []const u8 };
const TestSpec = struct {
    name: []const u8,
    path: []const u8,
    imports: []const Import = &.{},
    anon_imports: []const AnonImport = &.{},
    link_engine: bool = false,
};

fn mod(modules: *const Modules, id: M) *std.Build.Module {
    return modules[@backingInt(id)];
}

/// Register all test suites on the given step.
pub fn addAllTests(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.Optimize,
    modules: *const Modules,
    engine_lib: *std.Build.Step.Compile,
    test_step: *std.Build.Step,
    platform_step: ?*std.Build.Step,
) void {
    // ========================================
    // Layer 1: Core
    // ========================================
    const core_tests = [_]TestSpec{
        .{ .name = "v2-tests", .path = "tests/core/test_v2.zig", .anon_imports = &.{
            .{ "V2", "src/math/V2.zig" },
        } },
        .{ .name = "color-tests", .path = "tests/renderer/test_color.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "color", mod(modules, .color) },
        } },
        .{ .name = "vendored-color-tests", .path = "vendor/color/src/color_test.zig", .imports = &.{
            .{ "color", mod(modules, .color) },
        } },
    };

    // ========================================
    // Layer 2: ECS
    // ========================================
    const ecs_tests = [_]TestSpec{
        .{ .name = "ecs-tests", .path = "tests/ecs/test_component_storage.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
        }, .anon_imports = &.{
            .{ "ComponentStorage", "src/ecs/ComponentStorage.zig" },
        } },
        .{ .name = "tag-tests", .path = "tests/ecs/test_tag.zig", .imports = &.{
            .{ "ecs", mod(modules, .ecs) },
        }, .link_engine = true },
        .{ .name = "query-tests", .path = "tests/ecs/test_query.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "ecs", mod(modules, .ecs) },
        }, .link_engine = true },
        .{ .name = "world-tests", .path = "tests/ecs/test_world.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "scene", mod(modules, .scene) },
            .{ "ecs", mod(modules, .ecs) },
        }, .link_engine = true },
        .{ .name = "entity-generation-tests", .path = "tests/ecs/test_entity_generations.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "scene", mod(modules, .scene) },
            .{ "ecs", mod(modules, .ecs) },
        }, .link_engine = true },
        .{ .name = "world-query-tests", .path = "tests/ecs/test_world_queries.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "scene", mod(modules, .scene) },
            .{ "ecs", mod(modules, .ecs) },
        }, .link_engine = true },
        .{ .name = "collider-tests", .path = "tests/ecs/test_collider.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "ecs", mod(modules, .ecs) },
        }, .link_engine = true },
    };

    // ========================================
    // Layer 2B: Action system
    // ========================================
    const action_tests = [_]TestSpec{
        .{ .name = "action-tests", .path = "tests/ecs/test_action.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "Action", mod(modules, .action) },
        }, .link_engine = true },
        .{ .name = "action-bindings-tests", .path = "tests/ecs/test_action_bindings.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "Action", mod(modules, .action) },
        }, .link_engine = true },
        .{ .name = "collision-trigger-tests", .path = "tests/ecs/test_collision_trigger.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "Action", mod(modules, .action) },
            .{ "ecs", mod(modules, .ecs) },
        }, .link_engine = true },
        .{ .name = "solid-resolution-tests", .path = "tests/ecs/test_solid_resolution.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "ecs", mod(modules, .ecs) },
            .{ "systems", mod(modules, .systems) },
        }, .link_engine = true },
        .{ .name = "physics-tests", .path = "tests/ecs/test_physics.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "ecs", mod(modules, .ecs) },
            .{ "systems", mod(modules, .systems) },
        }, .link_engine = true },
        .{ .name = "text-align-tests", .path = "tests/ecs/test_text_align.zig", .imports = &.{
            .{ "ecs", mod(modules, .ecs) },
            .{ "renderer", mod(modules, .renderer) },
            .{ "assets", mod(modules, .assets) },
        }, .link_engine = true },
        .{ .name = "input-trigger-tests", .path = "tests/ecs/test_input_trigger.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "Action", mod(modules, .action) },
            .{ "platform", mod(modules, .platform) },
            .{ "ecs", mod(modules, .ecs) },
        }, .link_engine = true },
        .{ .name = "time-trigger-tests", .path = "tests/ecs/test_time_trigger.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "Action", mod(modules, .action) },
            .{ "ecs", mod(modules, .ecs) },
        }, .link_engine = true },
        .{ .name = "action-executor-tests", .path = "tests/ecs/test_action_executor.zig", .imports = &.{
            .{ "memory", mod(modules, .memory) },
            .{ "math", mod(modules, .math) },
            .{ "Action", mod(modules, .action) },
            .{ "ecs", mod(modules, .ecs) },
            .{ "game_state", mod(modules, .game_state) },
        }, .link_engine = true },
        .{ .name = "action-registry-tests", .path = "tests/ecs/test_action_registry.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "Action", mod(modules, .action) },
            .{ "ecs", mod(modules, .ecs) },
            .{ "scene-format", mod(modules, .scene_format) },
        }, .link_engine = true },
        .{ .name = "builtin-actions-tests", .path = "tests/ecs/test_builtin_actions.zig", .imports = &.{
            .{ "memory", mod(modules, .memory) },
            .{ "math", mod(modules, .math) },
            .{ "Action", mod(modules, .action) },
            .{ "ecs", mod(modules, .ecs) },
            .{ "game_state", mod(modules, .game_state) },
        }, .link_engine = true },
        .{ .name = "lifetime-system-tests", .path = "tests/ecs/test_lifetime_system.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "ecs", mod(modules, .ecs) },
            .{ "systems", mod(modules, .systems) },
        }, .link_engine = true },
        .{ .name = "state-text-system-tests", .path = "tests/systems/test_state_text_system.zig", .imports = &.{
            .{ "memory", mod(modules, .memory) },
            .{ "math", mod(modules, .math) },
            .{ "ecs", mod(modules, .ecs) },
            .{ "systems", mod(modules, .systems) },
            .{ "game_state", mod(modules, .game_state) },
            .{ "renderer", mod(modules, .renderer) },
        }, .link_engine = true },
    };

    // ========================================
    // Layer 2C: Game State
    // ========================================
    const game_state_tests = [_]TestSpec{
        .{ .name = "game-state-tests", .path = "tests/gameState/test_game_state_manager.zig", .imports = &.{
            .{ "memory", mod(modules, .memory) },
            .{ "game_state", mod(modules, .game_state) },
            .{ "math", mod(modules, .math) },
        } },
    };

    // ========================================
    // Layer 3: Collision Detection
    // ========================================
    const collision_tests = [_]TestSpec{
        .{ .name = "collision-tests", .path = "tests/collision/test_collision_detection.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "ecs", mod(modules, .ecs) },
            .{ "systems", mod(modules, .systems) },
        }, .link_engine = true },
    };

    // ========================================
    // Layer 4: Scene Format
    // ========================================
    const scene_tests = [_]TestSpec{
        .{ .name = "scene-lexer-tests", .path = "tests/scene-format/lexer_test.zig", .imports = &.{
            .{ "scene-format", mod(modules, .scene_format) },
        } },
        .{ .name = "scene-parser-tests", .path = "tests/scene-format/parser_test.zig", .imports = &.{
            .{ "scene-format", mod(modules, .scene_format) },
        } },
        .{ .name = "template-parser-tests", .path = "tests/scene-format/template_parser_test.zig", .imports = &.{
            .{ "scene-format", mod(modules, .scene_format) },
        } },
        .{ .name = "nested-block-parser-tests", .path = "tests/scene-format/parser_nested_blocks_test.zig", .imports = &.{
            .{ "scene-format", mod(modules, .scene_format) },
        } },
        .{ .name = "scene-writer-tests", .path = "tests/scene-format/writer_test.zig", .imports = &.{
            .{ "scene-format", mod(modules, .scene_format) },
        } },
        .{ .name = "scene-tests", .path = "tests/scene/test_scene_integration.zig", .imports = &.{
            .{ "scene-format", mod(modules, .scene_format) },
        } },
        .{ .name = "template-instantiation-tests", .path = "tests/scene/test_template_instantiation.zig", .imports = &.{
            .{ "memory", mod(modules, .memory) },
            .{ "scene-format", mod(modules, .scene_format) },
            .{ "ecs", mod(modules, .ecs) },
            .{ "scene", mod(modules, .scene) },
            .{ "assets", mod(modules, .assets) },
            .{ "math", mod(modules, .math) },
            .{ "Action", mod(modules, .action) },
            .{ "game_state", mod(modules, .game_state) },
        }, .link_engine = true },
        .{ .name = "action-instantiation-tests", .path = "tests/scene/test_action_instantiation.zig", .imports = &.{
            .{ "memory", mod(modules, .memory) },
            .{ "scene-format", mod(modules, .scene_format) },
            .{ "ecs", mod(modules, .ecs) },
            .{ "scene", mod(modules, .scene) },
            .{ "assets", mod(modules, .assets) },
            .{ "math", mod(modules, .math) },
            .{ "Action", mod(modules, .action) },
        }, .link_engine = true },
        .{ .name = "point-ownership-tests", .path = "tests/scene/test_point_ownership.zig", .imports = &.{
            .{ "memory", mod(modules, .memory) },
            .{ "scene-format", mod(modules, .scene_format) },
            .{ "ecs", mod(modules, .ecs) },
            .{ "scene", mod(modules, .scene) },
            .{ "assets", mod(modules, .assets) },
            .{ "math", mod(modules, .math) },
        }, .link_engine = true },
        .{ .name = "shape-instantiation-tests", .path = "tests/scene/test_shape_instantiation.zig", .imports = &.{
            .{ "memory", mod(modules, .memory) },
            .{ "scene-format", mod(modules, .scene_format) },
            .{ "ecs", mod(modules, .ecs) },
            .{ "scene", mod(modules, .scene) },
            .{ "assets", mod(modules, .assets) },
            .{ "math", mod(modules, .math) },
        }, .link_engine = true },
    };

    // ========================================
    // Layer 4B: UI
    // ========================================
    const ui_tests = [_]TestSpec{
        .{ .name = "ui-tests", .path = "tests/ui/test_layout.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "ui", mod(modules, .ui) },
        } },
        .{ .name = "ui-text-state-tests", .path = "tests/ui/test_text_state.zig", .imports = &.{
            .{ "ui", mod(modules, .ui) },
        } },
        .{ .name = "ui-widget-input-tests", .path = "tests/ui/test_widget_input.zig", .imports = &.{
            .{ "ui", mod(modules, .ui) },
        } },
    };

    // ========================================
    // Layer 4C: Renderer
    // ========================================
    const renderer_tests = [_]TestSpec{
        .{ .name = "shapes-tests", .path = "tests/renderer/test_shapes.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "renderer", mod(modules, .renderer) },
            .{ "visual", mod(modules, .visual) },
        }, .link_engine = true },
        .{ .name = "tessellation-tests", .path = "tests/renderer/test_tessellation.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "renderer", mod(modules, .renderer) },
            .{ "visual", mod(modules, .visual) },
        }, .link_engine = true },
    };

    // ========================================
    // Layer 4C2: Assets (fonts)
    // ========================================
    const asset_tests = [_]TestSpec{
        .{ .name = "font-reader-tests", .path = "tests/assets/test_font_reader.zig", .anon_imports = &.{
            .{ "FontReader", "src/assets/font/FontReader.zig" },
        } },
        .{ .name = "font-tests", .path = "tests/assets/test_font.zig", .imports = &.{
            .{ "assets", mod(modules, .assets) },
        }, .link_engine = true },
        .{ .name = "sdf-tests", .path = "tests/assets/test_sdf.zig", .imports = &.{
            .{ "assets", mod(modules, .assets) },
            .{ "math", mod(modules, .math) },
        }, .link_engine = true },
        .{ .name = "glyph-atlas-tests", .path = "tests/assets/test_glyph_atlas.zig", .imports = &.{
            .{ "assets", mod(modules, .assets) },
            .{ "math", mod(modules, .math) },
        }, .link_engine = true },
    };

    // ========================================
    // Layer 4D: ZXL
    // ========================================
    const zxl_tests = [_]TestSpec{
        .{ .name = "zxl-image-tests", .path = "tests/zxl/test_zxl_image.zig", .imports = &.{
            .{ "zxl", mod(modules, .zxl) },
            .{ "visual", mod(modules, .visual) },
        } },
        .{ .name = "zxl-reader-tests", .path = "tests/zxl/test_zxl_reader.zig", .imports = &.{
            .{ "zxl", mod(modules, .zxl) },
            .{ "visual", mod(modules, .visual) },
        } },
        .{ .name = "zxl-writer-tests", .path = "tests/zxl/test_zxl_writer.zig", .imports = &.{
            .{ "zxl", mod(modules, .zxl) },
            .{ "visual", mod(modules, .visual) },
        } },
    };

    // ========================================
    // Layer 5: Integration
    // ========================================
    const integration_tests = [_]TestSpec{
        .{ .name = "integration-tests", .path = "tests/integration/test_end_to_end.zig", .imports = &.{
            .{ "math", mod(modules, .math) },
            .{ "ecs", mod(modules, .ecs) },
            .{ "systems", mod(modules, .systems) },
        }, .link_engine = true },
        .{ .name = "engine-api-smoke-tests", .path = "tests/engine/test_engine_api_smoke.zig", .imports = &.{
            .{ "engine", mod(modules, .engine) },
        }, .link_engine = true },
    };

    // ========================================
    // Scene language (new grammar) + its language server
    // ========================================
    // Their tests live next to the code. Files import each other by path, so a
    // file's tests run once per root that reaches it; pick roots, not every file.
    const scene_fmt = b.createModule(.{
        .root_source_file = b.path("src/scene-format/lib.zig"),
        .target = target,
        .optimize = optimize,
    });
    const scene_lang_tests = [_]TestSpec{
        .{ .name = "scene-lang-ast-tests", .path = "src/scene-format/ast.zig" },
        .{ .name = "scene-lang-parser-tests", .path = "src/scene-format/parser_test.zig" },
        .{ .name = "scene-lang-ingest-tests", .path = "src/scene-format/ingest_test.zig" },
        .{ .name = "scene-lang-refs-tests", .path = "src/scene-format/resolve_refs.zig" },
        .{ .name = "scene-lang-schema-tests", .path = "src/scene-format/schema.zig" },
        .{ .name = "scene-lsp-server-tests", .path = "src/lsp/Server.zig", .imports = &.{
            .{ "scene_fmt", scene_fmt },
        } },
    };

    // Register all layers
    const all_layers = .{
        &core_tests,
        &ecs_tests,
        &action_tests,
        &game_state_tests,
        &collision_tests,
        &scene_tests,
        &ui_tests,
        &renderer_tests,
        &asset_tests,
        &zxl_tests,
        &integration_tests,
        &scene_lang_tests,
    };

    inline for (all_layers) |layer| {
        for (layer) |spec| {
            addTest(b, target, optimize, engine_lib, test_step, platform_step, spec);
        }
    }
}

fn addTest(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.builtin.Optimize,
    engine_lib: *std.Build.Step.Compile,
    test_step: *std.Build.Step,
    platform_step: ?*std.Build.Step,
    spec: TestSpec,
) void {
    const test_mod = b.addModule(spec.name, .{
        .root_source_file = b.path(spec.path),
        .target = target,
        .optimize = optimize,
    });

    for (spec.imports) |entry| {
        test_mod.addImport(entry[0], entry[1]);
    }

    for (spec.anon_imports) |entry| {
        const anon = b.createModule(.{
            .root_source_file = b.path(entry[1]),
        });
        for (spec.imports) |imp| {
            anon.addImport(imp[0], imp[1]);
        }
        test_mod.addImport(entry[0], anon);
    }

    const t = b.addTest(.{
        .name = spec.name,
        .root_module = test_mod,
    });

    if (spec.link_engine) {
        t.root_module.linkLibrary(engine_lib);
    }

    // Ensure platform libraries (e.g. Swift on macOS) are built before tests,
    // since modules transitively pull in platform linking requirements.
    if (platform_step) |step| {
        t.step.dependOn(step);
    }

    test_step.dependOn(&b.addRunArtifact(t).step);
}
