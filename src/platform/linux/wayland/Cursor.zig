//! The arrow. A Wayland window has to supply its own cursor image, or it keeps
//! whatever the last window set (a resize arrow from the title bar, say).
const std = @import("std");
const c = @import("c.zig").c;

const Self = @This();

const default_size = 24;

theme: *c.wl_cursor_theme,
surface: *c.wl_surface,
hotspot_x: i32,
hotspot_y: i32,

/// Null if the system has no usable cursor theme.
pub fn init(shm: *c.wl_shm, compositor: *c.wl_compositor, scale: u32) ?Self {
    const size: u32 = if (std.c.getenv("XCURSOR_SIZE")) |s|
        std.fmt.parseInt(u32, std.mem.span(s), 10) catch default_size
    else
        default_size;
    const theme = c.wl_cursor_theme_load(std.c.getenv("XCURSOR_THEME"), @intCast(size * scale), shm) orelse return null;

    const cursor = c.wl_cursor_theme_get_cursor(theme, "default") orelse
        c.wl_cursor_theme_get_cursor(theme, "left_ptr") orelse {
        c.wl_cursor_theme_destroy(theme);
        return null;
    };
    const image = cursor.*.images[0];
    const surface = c.wl_compositor_create_surface(compositor) orelse {
        c.wl_cursor_theme_destroy(theme);
        return null;
    };
    c.wl_surface_set_buffer_scale(surface, @intCast(scale));
    c.wl_surface_attach(surface, c.wl_cursor_image_get_buffer(image), 0, 0);
    c.wl_surface_damage(surface, 0, 0, std.math.maxInt(i32), std.math.maxInt(i32));
    c.wl_surface_commit(surface);

    return .{
        .theme = theme,
        .surface = surface,
        .hotspot_x = @intCast(image.*.hotspot_x / scale),
        .hotspot_y = @intCast(image.*.hotspot_y / scale),
    };
}

pub fn deinit(self: Self) void {
    c.wl_surface_destroy(self.surface);
    c.wl_cursor_theme_destroy(self.theme);
}

pub fn show(self: Self, pointer: *c.wl_pointer, enter_serial: u32) void {
    c.wl_pointer_set_cursor(pointer, enter_serial, self.surface, self.hotspot_x, self.hotspot_y);
}
