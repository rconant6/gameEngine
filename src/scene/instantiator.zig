const std = @import("std");
const Allocator = std.mem.Allocator;
const scene_format = @import("scene-format");
const SceneFile = scene_format.SceneFile;
const EntityDeclaration = scene_format.EntityDeclaration;
const ComponentDeclaration = scene_format.ComponentDeclaration;
const AssetDeclaration = scene_format.AssetDeclaration;
const SpriteBlock = scene_format.SpriteBlock;
const GenericBlock = scene_format.GenericBlock;
const plat = @import("platform");
const KeyCode = plat.KeyCode;
const MouseButton = plat.MouseButton;
const Property = scene_format.Property;
const Value = scene_format.Value;
const BaseType = scene_format.BaseType;
const math = @import("math");
const V2 = math.V2;
const WorldPoint = math.WorldPoint;
const ScreenPoint = math.ScreenPoint;
const ComponentRegistry = @import("ecs").ComponentRegistry;
const ShapeRegistry = @import("visual").ShapeRegistry;
const ColliderRegistry = @import("ecs").ColliderRegistry;
const Shapes = @import("visual").Shapes;

const ecs = @import("ecs");
const World = ecs.World;
const Entity = ecs.Entity;
const Components = ecs.comps;

const asset = @import("assets");
const Font = asset.Font;
const AssetManager = asset.AssetManager;

const rend = @import("renderer");
const Color = rend.Color;
const Colors = rend.Colors;
const CoordinateSpace = rend.CoordinateSpace;
const ScreenAnchor = rend.ScreenAnchor;

const acts = @import("action");
const Action = acts.Action;
const ActionTarget = acts.ActionTarget;
const ActionRegistry = acts.ActionRegistry;
const InputTrigger = acts.InputTrigger;
const CollisionTrigger = acts.CollisionTrigger;
const TimeTrigger = acts.TimeTrigger;
const log = @import("debug").log;

pub const InstantiatorError = error{
    ShapeBuilding,
    InvalidValue,
    MissingAssetPath,
    MissingRequiredField,
    NotOptionalValue,
    UnableToFindFont,
    UnableToLoadFont,
    UnknownComponent,
    UnknownProperty,
    UnknownActionType,

    ArrayTypeMismatch,
    BoolTypeMismatch,
    ColorTypeMismatch,
    EnumTypeMismatch,
    FloatTypeMismatch,
    IntTypeMismatch,
    OptionalTypeMismatch,
    PointerTypeMismatch,
    StringTypeMismatch,
    TypeMismatch,
    UnionTypeMismatch,
    V2ITypeMismatch,
    V2TypeMismatch,

    Unimplemented,
    UnimplementedTopLevel,
};

pub const Instantiator = struct {
    persistent: Allocator,
    last_instantiated_entities: std.ArrayList(Entity),
    world: *World,
    assets: *AssetManager,
    in_screen_space: bool = false,
    // late-bound by Engine.init (re-seat section): the action registry (decode
    // source) and the game arena that decoded action params live in.
    actions: *const ActionRegistry = undefined,
    game: Allocator = undefined,

    pub fn init(persistent: Allocator, world: *World, assets: *AssetManager) Instantiator {
        return .{
            .persistent = persistent,
            .last_instantiated_entities = .empty,
            .world = world,
            .assets = assets,
        };
    }
    pub fn deinit(self: *Instantiator) void {
        self.last_instantiated_entities.deinit(self.persistent);
    }
    pub fn clearLastInstantiated(self: *Instantiator, world: *World) void {
        for (self.last_instantiated_entities.items) |entity_id| {
            world.destroyEntity(entity_id);
        }
        self.last_instantiated_entities.clearRetainingCapacity();
    }

    pub fn instantiate(
        self: *Instantiator,
        scene_file: *const SceneFile,
    ) !void {
        self.last_instantiated_entities.clearRetainingCapacity();

        return for (scene_file.decls) |*decl| {
            switch (decl.*) {
                .scene => |*scene_decl| {
                    try self.instantiateScene(scene_decl);
                },
                .asset => |*asset_decl| try self.instantiateAsset(
                    asset_decl,
                ),
                .entity => |*entity_decl| try self.instantiateEntity(
                    entity_decl,
                ),
                .template => return error.TEMPLEATE,
                else => {
                    // NOTE: .component cannot be at top level
                },
            }
        };
    }

    pub fn instantiateScene(
        self: *Instantiator,
        scene: *const scene_format.SceneDeclaration,
    ) !void {
        for (scene.decls) |*decl| {
            switch (decl.*) {
                .entity => |*entity_decl| {
                    try self.instantiateEntity(entity_decl);
                },
                .scene => |*nested_scene| {
                    try self.instantiateScene(nested_scene);
                },
                .asset => |*nested_asset| {
                    try self.instantiateAsset(nested_asset);
                },
                else => {
                    // NOTE: .component cannot be at top level
                },
            }
        }
    }

    pub fn instantiateEntity(
        self: *Instantiator,
        entity_decl: *const EntityDeclaration,
    ) !void {
        const entity = try self.world.createEntity();
        try self.last_instantiated_entities.append(self.persistent, entity);

        for (entity_decl.components) |comp_decl| {
            switch (comp_decl) {
                inline else => |comp| {
                    if (std.mem.eql(u8, comp.name, "UIElement")) {
                        self.in_screen_space = true;
                        break;
                    }
                },
            }
        }
        for (entity_decl.components) |*comp_decl| {
            try self.addComponent(entity, comp_decl);
        }
    }

    // MARK: Assets
    pub fn instantiateAsset(
        self: *Instantiator,
        asset_decl: *const AssetDeclaration,
    ) !void {
        const asset_type = asset_decl.asset_type;
        return switch (asset_type) {
            .font => {
                self.instantiateFont(asset_decl) catch {
                    return InstantiatorError.UnableToLoadFont;
                };
            },
            .zxl => {
                self.instantiateZxl(asset_decl) catch {
                    return InstantiatorError.UnableToLoadFont; // reuse for now
                };
            },
        };
    }

    fn instantiateFont(
        self: *Instantiator,
        asset_decl: *const AssetDeclaration,
    ) !void {
        const props = asset_decl.properties orelse return;

        if (getProperty(props, "abs_path")) |prop| {
            const abs_path = try self.extractValueForType([]const u8, prop.value) orelse
                return InstantiatorError.NotOptionalValue;
            try self.assets.loadFontFromPath(asset_decl.name, abs_path);
        } else if (getProperty(props, "filename")) |f| {
            const file = try self.extractValueForType([]const u8, f.value) orelse
                return InstantiatorError.NotOptionalValue;
            if (getProperty(props, "path")) |p| {
                const path = try self.extractValueForType([]const u8, p.value) orelse
                    return InstantiatorError.NotOptionalValue;
                const full = try std.fs.path.join(self.persistent, &.{ path, file });
                defer self.persistent.free(full);
                try self.assets.loadFontFromPath(asset_decl.name, full);
            } else {
                try self.assets.loadFont(asset_decl.name, file);
            }
        } else {
            return InstantiatorError.MissingAssetPath;
        }
    }

    fn instantiateZxl(
        self: *Instantiator,
        asset_decl: *const AssetDeclaration,
    ) !void {
        const props = asset_decl.properties orelse return;

        const full_path = if (getProperty(props, "filename")) |f| blk: {
            const file = try self.extractValueForType(
                []const u8,
                f.value,
            ) orelse return InstantiatorError.NotOptionalValue;

            if (getProperty(props, "path")) |p| {
                const path = try self.extractValueForType(
                    []const u8,
                    p.value,
                ) orelse return InstantiatorError.NotOptionalValue;

                break :blk try std.fs.path.join(self.persistent, &.{ path, file });
            } else {
                break :blk try self.persistent.dupe(u8, file);
            }
        } else {
            return InstantiatorError.MissingAssetPath;
        };
        defer self.persistent.free(full_path);

        try self.assets.loadZxl(asset_decl.name, full_path);
    }

    // MARK: Components
    pub fn addComponent(
        self: *Instantiator,
        entity: Entity,
        comp_decl: *const ComponentDeclaration,
    ) !void {
        const comp_name = switch (comp_decl.*) {
            .generic => |g| g.name,
            .sprite => |s| s.name,
            .collider => |c| c.name,
        };

        if (std.mem.eql(u8, comp_name, "OnCollision")) {
            const component = try self.buildTriggerComponent(Components.OnCollision, CollisionTrigger, comp_decl.generic);
            errdefer {
                for (component.triggers) |trigger| {
                    self.persistent.free(trigger.other_tag_pattern);
                }
            }
            try self.world.addComponent(entity, Components.OnCollision, component);
            return;
        }
        if (std.mem.eql(u8, comp_name, "OnInput")) {
            const component = try self.buildTriggerComponent(Components.OnInput, InputTrigger, comp_decl.generic);
            try self.world.addComponent(entity, Components.OnInput, component);
            return;
        }
        if (std.mem.eql(u8, comp_name, "OnTimer")) {
            const component = try self.buildTriggerComponent(Components.OnTimer, TimeTrigger, comp_decl.generic);
            try self.world.addComponent(entity, Components.OnTimer, component);
            return;
        }
        if (std.mem.eql(u8, comp_name, "Tag")) {
            const props = comp_decl.generic.properties orelse
                return InstantiatorError.MissingRequiredField;
            const tag_prop = getProperty(props, "tags") orelse
                return InstantiatorError.MissingRequiredField;
            const tag_str = try self.extractValueForType([]const u8, tag_prop.value) orelse
                return InstantiatorError.MissingRequiredField;
            try self.world.addComponent(entity, Components.Tag, Components.Tag.init(tag_str));
            return;
        }

        switch (comp_decl.*) {
            .collider => |c| {
                const shape_index = ColliderRegistry.getColliderIndex(c.shape_type) orelse
                    return InstantiatorError.UnknownComponent;
                inline for (ColliderRegistry.shape_names, 0..) |_, i| {
                    if (shape_index == i) {
                        const ShapeType = ColliderRegistry.shape_types[i];
                        const collider = try self.buildColliderComponent(ShapeType, c);
                        try self.world.addComponent(entity, Components.Collider, collider);
                        return;
                    }
                }
            },
            .sprite => |s| {
                const shape_index = ShapeRegistry.getShapeIndex(s.shape_type) orelse
                    return InstantiatorError.UnknownComponent;
                inline for (ShapeRegistry.shape_names, 0..) |_, i| {
                    if (shape_index == i) {
                        const ShapeType = ShapeRegistry.shape_types[i];
                        const sprite = try self.buildSpriteComponent(
                            ShapeType,
                            s,
                        );
                        try self.world.addComponent(entity, Components.Sprite, sprite);
                        return;
                    }
                }
            },
            .generic => |g| {
                const comp_index = ComponentRegistry.getComponentIndex(comp_name) orelse
                    return InstantiatorError.UnknownComponent;
                inline for (ComponentRegistry.component_names, 0..) |_, i| {
                    if (comp_index == i) {
                        const ComponentType = ComponentRegistry.component_types[i];
                        var component = try self.buildGenericComponent(
                            ComponentType,
                            g,
                        );
                        // String fields built by buildGenericComponent are borrowed
                        // AST slices. For components that outlive the AST and own
                        // their strings, dupe + set the owned flag here.
                        try self.takeOwnershipOfStrings(ComponentType, &component);
                        try self.world.addComponent(entity, ComponentType, component);
                        return;
                    }
                }
            },
        }
    }

    // After buildGenericComponent, string fields are borrowed AST slices. For
    // components that own their strings past the AST's lifetime, dupe into the
    // persistent allocator and flag the copy. Anything not listed here keeps
    // borrowing (fine for transient/each-frame-matched strings). deinit on each
    // component frees only the flagged copies; ComponentStorage.remove invokes it.
    fn takeOwnershipOfStrings(
        self: *Instantiator,
        comptime ComponentType: type,
        component: *ComponentType,
    ) !void {
        if (ComponentType == Components.Text) {
            component.text = try self.persistent.dupe(u8, component.text);
            component.text_owned = true;
            component.font_name = try self.persistent.dupe(u8, component.font_name);
            component.font_owned = true;
        } else if (ComponentType == Components.ZxlSprite) {
            component.asset_name = try self.persistent.dupe(u8, component.asset_name);
            component.asset_name_owned = true;
        }
    }

    fn buildGenericComponent(
        self: *Instantiator,
        comptime ComponentType: type,
        comp: GenericBlock,
    ) !ComponentType {
        var component: ComponentType = getDefaultValue(ComponentType);

        if (comp.properties) |props| {
            for (props) |prop| {
                var field_found = false;

                inline for (@typeInfo(ComponentType).@"struct".field_names, @typeInfo(ComponentType).@"struct".field_types) |field_name, FieldT| {
                    if (std.mem.eql(u8, field_name, prop.name)) {
                        field_found = true;

                        const field_value = try self.extractValueForType(
                            FieldT,
                            prop.value,
                        );
                        if (field_value) |val|
                            @field(component, field_name) = val;
                        break;
                    }
                }

                if (!field_found) {
                    return InstantiatorError.UnknownProperty;
                }
            }
        }
        return component;
    }

    fn shapeOwnsPoints(comptime T: type) bool {
        return @hasField(T, "points") and
            @hasDecl(T, "init") and
            @hasDecl(T, "deinit");
    }

    fn buildSpriteComponent(
        self: *Instantiator,
        comptime ShapeType: type,
        sprite: SpriteBlock,
    ) !Components.Sprite {
        var component = std.mem.zeroInit(Components.Sprite, .{});

        const owns_points = comptime shapeOwnsPoints(ShapeType);
        var raw_points: []const V2 = &.{};
        var shape: ShapeType = if (comptime owns_points)
            undefined
        else
            std.mem.zeroInit(ShapeType, .{});

        // For screen space shapes, geometry should be centered at (0,0)
        // and positioning comes from the entity's UIElement component
        const is_screen_space: bool = self.in_screen_space;

        if (sprite.properties) |props| {
            for (props) |prop| {
                var field_found = false;

                // NOTE: this handles non-shape related fields (colors etc.)
                inline for (@typeInfo(Components.Sprite).@"struct".field_names, @typeInfo(Components.Sprite).@"struct".field_types) |field_name, FieldT| {
                    if (std.mem.eql(u8, field_name, prop.name)) {
                        field_found = true;
                        const field_value = try self.extractValueForType(
                            FieldT,
                            prop.value,
                        );
                        if (field_value) |val| {
                            @field(component, field_name) = val;
                        }
                        break;
                    }
                }
                // NOTE: shape's fields are mixed in with sprite's in .scene files
                if (!field_found) {
                    inline for (@typeInfo(ShapeType).@"struct".field_names, @typeInfo(ShapeType).@"struct".field_types) |shape_name, ShapeF| {
                        if (std.mem.eql(u8, shape_name, prop.name)) {
                            if (comptime owns_points) {
                                if (std.mem.eql(u8, shape_name, "points")) {
                                    raw_points = try self.extractValueForType(
                                        []const V2,
                                        prop.value,
                                    ) orelse return InstantiatorError.InvalidValue;
                                    field_found = true;
                                    break;
                                }
                                return InstantiatorError.UnknownProperty;
                            }

                            if (is_screen_space and
                                (std.mem.eql(u8, shape_name, "center") or
                                    std.mem.eql(u8, shape_name, "origin")))
                            {
                                field_found = true;
                                break;
                            }

                            field_found = true;
                            const field_value = try self.extractValueForType(
                                ShapeF,
                                prop.value,
                            );
                            if (field_value) |val| {
                                @field(shape, shape_name) = val;
                            }
                            break;
                        }
                    }
                }

                if (!field_found) {
                    return InstantiatorError.UnknownProperty;
                }
            }
        }
        component.space = if (self.in_screen_space) .screen else .world;

        if (comptime owns_points) {
            defer self.persistent.free(raw_points);
            const owned = try ShapeType.init(self.persistent, raw_points);
            component.geometry = ShapeRegistry.createShapeUnion(ShapeType, owned);
        } else {
            component.geometry = ShapeRegistry.createShapeUnion(ShapeType, shape);
        }

        return component;
    }

    fn buildColliderComponent(
        self: *Instantiator,
        comptime ColliderShapeType: type,
        collider_block: SpriteBlock,
    ) !Components.Collider {
        var shape_data: ColliderShapeType = std.mem.zeroes(ColliderShapeType);

        if (collider_block.properties) |props| {
            for (props) |prop| {
                inline for (@typeInfo(ColliderShapeType).@"struct".field_names, @typeInfo(ColliderShapeType).@"struct".field_types) |field_name, FieldT| {
                    if (std.mem.eql(u8, field_name, prop.name)) {
                        const field_value = try self.extractValueForType(
                            FieldT,
                            prop.value,
                        );
                        if (field_value) |val| {
                            @field(shape_data, field_name) = val;
                        }
                    }
                }
            }
        }

        const collider_data = ColliderRegistry.createColliderUnion(
            ColliderShapeType,
            shape_data,
        );

        // `solid` is a Collider-level field (not part of the shape), so the
        // shape-field loop above skips it — read it here. Optional; defaults false.
        var solid = false;
        if (collider_block.properties) |props| {
            if (getProperty(props, "solid")) |prop| {
                solid = (try self.extractValueForType(bool, prop.value)) orelse false;
            }
        }

        return Components.Collider{
            .collider = collider_data,
            .solid = solid,
        };
    }
    fn buildTriggerComponent(
        self: *Instantiator,
        comptime ComponentType: type,
        comptime TriggerType: type,
        comp: GenericBlock,
    ) !ComponentType {
        var triggers: std.ArrayList(TriggerType) = .empty;
        errdefer triggers.deinit(self.persistent);

        if (comp.nested_blocks) |blocks| {
            for (blocks) |*nested_block| {
                if (std.mem.eql(u8, nested_block.name, "trigger")) {
                    const trigger = try self.buildTrigger(TriggerType, nested_block.*);
                    try triggers.append(self.persistent, trigger);
                }
            }
        }

        return ComponentType{
            .triggers = try triggers.toOwnedSlice(self.persistent),
        };
    }

    fn buildTrigger(
        self: *Instantiator,
        comptime TriggerType: type,
        trigger_block: GenericBlock,
    ) !TriggerType {
        var trigger: TriggerType = undefined;

        if (trigger_block.properties) |props| {
            inline for (@typeInfo(TriggerType).@"struct".field_names, @typeInfo(TriggerType).@"struct".field_types, @typeInfo(TriggerType).@"struct".field_attrs) |field_name, FieldT, attrs| {
                if (std.mem.eql(u8, field_name, "actions")) {
                    // NOTE: skip the actions, will build at the end
                } else if (@typeInfo(FieldT) == .@"union") {
                    var union_value: ?FieldT = null;
                    inline for (@typeInfo(FieldT).@"union".field_names, @typeInfo(FieldT).@"union".field_types) |union_name, UnionF| {
                        if (getProperty(props, union_name)) |prop| {
                            const value = try self.extractValueForType(UnionF, prop.value) orelse {
                                return InstantiatorError.MissingRequiredField;
                            };
                            union_value = @unionInit(FieldT, union_name, value);
                            break;
                        }
                    }
                    if (union_value) |uv| {
                        @field(trigger, field_name) = uv;
                    } else {
                        return InstantiatorError.MissingRequiredField;
                    }
                } else {
                    if (getProperty(props, field_name)) |prop| {
                        const extracted = try self.extractValueForType(
                            FieldT,
                            prop.value,
                        ) orelse
                            return InstantiatorError.MissingRequiredField;
                        // other_tag_pattern is a borrowed AST slice; the trigger
                        // outlives the AST, so it must own its copy (freed in
                        // CollisionTrigger.deinit). Other string fields are matched
                        // against live data each frame and don't escape, but this
                        // one is stored on the component.
                        if (comptime std.mem.eql(u8, field_name, "other_tag_pattern")) {
                            @field(trigger, field_name) = try self.persistent.dupe(u8, extracted);
                        } else {
                            @field(trigger, field_name) = extracted;
                        }
                    } else if (attrs.defaultValue(FieldT)) |default| {
                        @field(trigger, field_name) = default;
                    } else {
                        return InstantiatorError.MissingRequiredField;
                    }
                }
            }
        }

        // Mark the duped pattern as owned so deinit frees it (a hand-rolled
        // trigger leaves this false and keeps its literal).
        if (@hasField(TriggerType, "pattern_owned")) {
            trigger.pattern_owned = true;
        }

        // If action-building fails below, the pattern we just duped would leak —
        // the component never reaches storage so CollisionTrigger.deinit is never
        // called. Free it on the error path.
        errdefer if (@hasField(TriggerType, "other_tag_pattern")) {
            if (trigger.pattern_owned) self.persistent.free(trigger.other_tag_pattern);
        };

        var actions: std.ArrayList(Action) = .empty;
        errdefer actions.deinit(self.persistent);
        if (trigger_block.nested_blocks) |blocks| {
            for (blocks) |*nested_block| {
                if (std.mem.eql(u8, nested_block.name, "action")) {
                    const action = try self.buildAction(nested_block.*);
                    try actions.append(self.persistent, action);
                }
            }
        }

        trigger.actions = try actions.toOwnedSlice(self.persistent);
        return trigger;
    }

    fn buildAction(
        self: *Instantiator,
        action_block: GenericBlock,
    ) !Action {
        const props = action_block.properties orelse
            return InstantiatorError.MissingRequiredField;

        const type_str = if (getProperty(props, "type")) |type_prop|
            try self.extractValueForType([]const u8, type_prop.value) orelse
                return InstantiatorError.MissingRequiredField
        else
            return InstantiatorError.MissingRequiredField;

        var priority: i32 = 0;
        if (getProperty(props, "priority")) |priority_prop| {
            priority = try self.extractValueForType(i32, priority_prop.value) orelse 0;
        }

        const id = self.actions.lookup(type_str) orelse {
            log.err(
                .scene,
                "unknown action type '{s}' at line {d}",
                .{ type_str, action_block.location.line },
            );
            return InstantiatorError.UnknownActionType;
        };

        // decode params into the GAME arena (per-playthrough, reclaimed on reset)
        const entry = self.actions.get(id);
        const params = try entry.decode(self.game, props);

        return Action{
            .id = id,
            .params = params,
            .priority = priority,
        };
    }

    fn extractValueForType(
        self: *Instantiator,
        comptime T: type,
        value: Value,
    ) !?T {
        switch (@typeInfo(T)) {
            .float => {
                // T is f32 or f64
                return switch (value) {
                    .number => |n| @floatCast(n),
                    else => InstantiatorError.FloatTypeMismatch,
                };
            },
            .int => {
                // T is i32, u8, u32...
                return switch (value) {
                    .number => |n| @intFromFloat(n),
                    else => InstantiatorError.IntTypeMismatch,
                };
            },
            .bool => {
                return switch (value) {
                    .boolean => |b| b,
                    else => InstantiatorError.BoolTypeMismatch,
                };
            },
            .pointer => |ptr_info| {
                // For []const u8 (strings)
                if (ptr_info.size == .slice and ptr_info.child == u8) {
                    return switch (value) {
                        .string => |s| s,
                        else => InstantiatorError.StringTypeMismatch,
                    };
                }
                // For []const V2 (point arrays for polygons)
                if (ptr_info.size == .slice and ptr_info.child == V2) {
                    return switch (value) {
                        .array => |arr| blk: {
                            const points = try self.persistent.alloc(V2, arr.len);
                            for (arr, 0..) |val, i| {
                                switch (val) {
                                    .vector => |v| {
                                        points[i] = V2{
                                            .x = @floatCast(v[0]),
                                            .y = @floatCast(v[1]),
                                        };
                                    },
                                    else => {
                                        self.persistent.free(points);
                                        return InstantiatorError.ArrayTypeMismatch;
                                    },
                                }
                            }
                            break :blk points;
                        },
                        else => InstantiatorError.ArrayTypeMismatch,
                    };
                }
                return InstantiatorError.PointerTypeMismatch;
            },
            .@"struct" => {
                // For V2, V2I, Color, FontHandle...
                if (T == V2) {
                    return switch (value) {
                        .vector => |v| V2{
                            .x = @floatCast(v[0]),
                            .y = @floatCast(v[1]),
                        },
                        else => InstantiatorError.V2TypeMismatch,
                    };
                }
                if (T == math.V2I) {
                    return switch (value) {
                        .vector => |v| math.V2I{
                            .x = @intFromFloat(v[0]),
                            .y = @intFromFloat(v[1]),
                        },
                        else => InstantiatorError.V2ITypeMismatch,
                    };
                }
                if (T == Color) {
                    return switch (value) {
                        .color => |c| Color.initFromU32Hex(c),
                        else => InstantiatorError.ColorTypeMismatch,
                    };
                }
                return InstantiatorError.TypeMismatch;
            },
            .optional => |o| {
                const Child = o.child;
                if (Child == Color) {
                    return switch (value) {
                        .color => |c| Color.initFromU32Hex(c),
                        else => return null,
                    };
                } else if (Child == ShapeRegistry.getShapeType(@typeName(o.child))) {
                    // TODO buildShape
                    return InstantiatorError.ShapeBuilding;
                }
                return InstantiatorError.OptionalTypeMismatch;
            },
            .@"enum" => {
                if (value == .string) {
                    return std.meta.stringToEnum(T, value.string) orelse
                        InstantiatorError.EnumTypeMismatch;
                }
                return InstantiatorError.EnumTypeMismatch;
            },
            .@"union" => {
                return InstantiatorError.UnionTypeMismatch;
            },
            else => return InstantiatorError.TypeMismatch,
        }
        return InstantiatorError.TypeMismatch;
    }
};

fn getDefaultValue(comptime T: type) T {
    const type_info = @typeInfo(T);
    return switch (type_info) {
        .void => {},
        .int, .comptime_int => 0,
        .float, .comptime_float => 0.0,
        .bool => false,
        .optional => null,
        .pointer => |ptr_info| {
            if (ptr_info.size == .slice) {
                return &[_]std.meta.Child(T){};
            }
            @compileError("Cannot provide default for pointer type: " ++ @typeName(T));
        },
        .@"struct" => |struct_info| {
            var result: T = undefined;
            inline for (struct_info.field_names, struct_info.field_types, struct_info.field_attrs) |field_name, FieldT, attrs| {
                if (attrs.defaultValue(FieldT)) |default_val| {
                    @field(result, field_name) = default_val;
                } else {
                    @field(result, field_name) = getDefaultValue(FieldT);
                }
            }
            return result;
        },
        .array => |array_info| {
            var result: T = undefined;
            inline for (0..array_info.len) |i| {
                result[i] = getDefaultValue(array_info.child);
            }
            return result;
        },
        .@"enum" => |enum_info| {
            if (enum_info.field_names.len > 0) {
                return @fromBackingInt(@intCast(enum_info.field_values[0]));
            }
            @compileError("Cannot provide default for empty enum: " ++ @typeName(T));
        },
        .@"union" => |union_info| {
            if (union_info.field_names.len > 0) {
                const field_value = getDefaultValue(union_info.field_types[0]);
                return @unionInit(T, union_info.field_names[0], field_value);
            }
            @compileError("Cannot provide default for empty union: " ++ @typeName(T));
        },
        else => @compileError("Cannot provide default value for type: " ++ @typeName(T)),
    };
}

fn getProperty(props: []const Property, property: []const u8) ?Property {
    for (props) |prop| {
        if (std.mem.eql(u8, prop.name, property)) return prop;
    }

    return null;
}
