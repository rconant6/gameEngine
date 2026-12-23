const std = @import("std");
const Entity = @import("Entity.zig");

// ComponentTypes = .{*ComponentStorage(Transform), *ComponentStorage(Velocity)}
pub fn Query(comptime ComponentTypes: type) type {
    return struct {
        const ComponentPointers = buildComponentPointers(ComponentTypes);

        pub const Entry = struct {
            entity: Entity,
            components: ComponentPointers, // Tuple of component pointers

            pub fn get(
                self: Entry,
                comptime index: usize,
            ) @typeInfo(ComponentPointers).@"struct".field_types[index] {
                return @field(self.components, std.fmt.comptimePrint("{d}", .{index}));
            }
        };

        storages: ComponentTypes, // Tuple of storage pointers
        primary_index: usize, // Which storage to interate (smallest?)
        current_index: usize, // Current position in primary storage dense array
        generations: []const u32, // borrowed from World. valid for lifetime

        pub fn init(storages: ComponentTypes, generations: []const u32) @This() {
            return .{
                .storages = storages,
                .primary_index = 0,
                .current_index = 0,
                .generations = generations,
            };
        }

        pub fn next(self: *@This()) ?Entry {
            @setEvalBranchQuota(10000);
            const num_storages = @typeInfo(ComponentTypes).@"struct".field_names.len;

            inline for (0..num_storages) |i| {
                if (i == self.primary_index) {
                    const primary_storage = @field(self.storages, std.fmt.comptimePrint(
                        "{d}",
                        .{i},
                    ));

                    while (self.current_index < primary_storage.dense.items.len) {
                        const entity_id = primary_storage.entities.items[self.current_index];
                        self.current_index += 1;

                        var valid = true;
                        inline for (@typeInfo(ComponentTypes).@"struct".field_names, 0..) |field_name, j| {
                            if (j == i) continue; // Skip primary
                            const store = @field(self.storages, field_name);
                            if (!store.has(entity_id)) {
                                valid = false;
                                break;
                            }
                        }

                        if (!valid) continue;

                        var component_ptrs: ComponentPointers = undefined;
                        inline for (@typeInfo(ComponentTypes).@"struct".field_names, 0..) |field_name, j| {
                            const store = @field(self.storages, field_name);
                            const ptr = store.getMut(entity_id).?;
                            @field(component_ptrs, std.fmt.comptimePrint(
                                "{d}",
                                .{j},
                            )) = ptr;
                        }

                        return Entry{
                            .entity = Entity{
                                .id = entity_id,
                                .gen = self.generations[entity_id],
                            },
                            .components = component_ptrs,
                        };
                    }
                }
            }

            return null;
        }

        fn findSmallestStorage(self: *const @This()) usize {
            var min: usize = std.math.maxInt(usize);
            var minIndex: usize = 0;

            inline for (@typeInfo(ComponentTypes).@"struct".field_names, 0..) |field_name, i| {
                const store = @field(self.storages, field_name);
                const len = store.dense.items.len;
                if (len < min) {
                    min = len;
                    minIndex = i;
                }
            }

            return minIndex;
        }

        fn buildComponentPointers(comptime StorageTypes: type) type {
            const storage_fields = @typeInfo(StorageTypes).@"struct".field_types;
            var types: [storage_fields.len]type = undefined;
            for (storage_fields, 0..) |FieldT, i| {
                const StorageType = std.meta.Child(FieldT);
                types[i] = *StorageType.ComponentType;
            }
            return @Tuple(&types);
        }
    };
}
