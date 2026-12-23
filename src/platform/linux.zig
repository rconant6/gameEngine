const std = @import("std");
const Allocator = std.mem.Allocator;
const log = @import("debug").log;
const plat = @import("platform.zig");
const Capabilities = plat.Capabilities;
const DisplayInfo = plat.DisplayInfo;
const Event = plat.Event;
const WindowConfig = plat.WindowConfig;
const wl = @import("linux/wayland.zig");
const WaylandState = wl.WaylandState;
const WindowState = wl.WindowState;
const Proxy = wl.Proxy;
const handlers = wl.handlers;
const c = wl.c;

const dmabuf_feedback_version = 4;

var persistent: Allocator = undefined;
var ws: *WaylandState = undefined;
var active_window: ?*Window = null;

/// Read by the renderer. Must match `WaylandHandles` in vulkan/support/Surface.zig.
const WindowHandle = extern struct {
    display: *anyopaque,
    surface: *anyopaque,
    drm_device: u64,
};

pub const Window = struct {
    state: WindowState,
    handle: WindowHandle,

    pub fn deinit(self: *Window) void {
        self.state.events.deinit();

        ws.active_window = null;
        active_window = null;
        if (self.state.dmabuf_feedback) |feedback|
            c.zwp_linux_dmabuf_feedback_v1_destroy(@ptrCast(@alignCast(feedback.ptr)));
        if (self.state.frame) |frame| c.libdecor_frame_unref(frame);
        c.wl_surface_destroy(@ptrCast(@alignCast(self.state.surface.proxy.ptr)));

        persistent.destroy(self);
        log.info(.platform, "Linux Window deinit complete", .{});
    }

    pub fn shouldClose(self: *const Window) bool {
        return self.state.should_close;
    }
};

pub fn init(p_gpa: Allocator, io: std.Io, env: *std.process.Environ.Map) !void {
    _ = io;
    _ = env;
    persistent = p_gpa;
    ws = try p_gpa.create(WaylandState);
    errdefer p_gpa.destroy(ws);

    const display = c.wl_display_connect(null) orelse return error.WaylandConnectFailed;
    log.info(.platform, "Wayland display connected", .{});
    ws.* = .{
        .display = display,
        .registry = c.wl_display_get_registry(display) orelse return error.WaylandRegistryFailed,
    };

    // Lives in `ws` because the listener keeps a pointer to it: the compositor
    // can announce globals (a new monitor) at any time.
    ws.registry_proxy = .{
        .ptr = @ptrCast(ws.registry),
        .handler = handlers.onRegistryEvent,
        .ctx = ws,
    };
    ws.registry_proxy.listen();
    _ = c.wl_display_roundtrip(ws.display); // fills BoundObject.name/version for known globals

    const compositor_raw = c.wl_registry_bind(
        ws.registry,
        ws.compositor.name,
        &c.wl_compositor_interface,
        @min(ws.compositor.version, 4),
    ) orelse return error.WaylandBindCompositorFailed;
    ws.compositor.proxy = .{ .ptr = compositor_raw, .handler = handlers.onCompositorEvent, .ctx = ws };
    ws.compositor.proxy.listen();

    if (ws.shm_name != 0)
        ws.shm = @ptrCast(@alignCast(c.wl_registry_bind(ws.registry, ws.shm_name, &c.wl_shm_interface, 1)));

    ws.decor = c.libdecor_new(ws.display, &handlers.decor_interface) orelse return error.LibdecorInitFailed;

    if (ws.seat.name != 0) {
        const seat_raw = c.wl_registry_bind(
            ws.registry,
            ws.seat.name,
            &c.wl_seat_interface,
            @min(ws.seat.version, 5),
        ) orelse return error.WaylandBindSeatFailed;
        ws.seat.proxy = .{ .ptr = seat_raw, .handler = handlers.onSeatEvent, .ctx = ws };
        ws.seat.proxy.listen();
    }

    if (ws.output.name != 0) {
        const output_raw = c.wl_registry_bind(
            ws.registry,
            ws.output.name,
            &c.wl_output_interface,
            @min(ws.output.version, 2),
        ) orelse return error.WaylandBindOutputFailed;
        ws.output.proxy = .{ .ptr = output_raw, .handler = handlers.onOutputEvent, .ctx = ws };
        ws.output.proxy.listen();
    }

    // Only used to pick the GPU the compositor is on. Surface feedback is new in v4.
    if (hasDmabufFeedback()) {
        const dmabuf_raw = c.wl_registry_bind(
            ws.registry,
            ws.dmabuf.name,
            &c.zwp_linux_dmabuf_v1_interface,
            dmabuf_feedback_version,
        ) orelse return error.WaylandBindDmabufFailed;
        ws.dmabuf.proxy = .{ .ptr = dmabuf_raw, .handler = handlers.onZwpLinuxDmabuf, .ctx = ws };
        ws.dmabuf.proxy.listen();
    }

    _ = c.wl_display_roundtrip(ws.display); // fires output mode/scale + seat capabilities (which binds the devices)

    log.info(.platform, "Wayland init complete", .{});
}

pub fn deinit() void {
    if (ws.has_keyboard) {
        c.wl_keyboard_release(@ptrCast(@alignCast(ws.keyboard.proxy.ptr)));
    }
    if (ws.has_pointer) {
        c.wl_pointer_release(@ptrCast(@alignCast(ws.pointer.proxy.ptr)));
    }
    if (hasDmabufFeedback())
        c.zwp_linux_dmabuf_v1_destroy(@ptrCast(@alignCast(ws.dmabuf.proxy.ptr)));
    if (ws.output.name != 0)
        c.wl_proxy_destroy(@ptrCast(@alignCast(ws.output.proxy.ptr)));
    if (ws.seat.name != 0)
        c.wl_proxy_destroy(@ptrCast(@alignCast(ws.seat.proxy.ptr)));
    if (ws.decor) |decor| c.libdecor_unref(decor);
    if (ws.cursor) |cursor| cursor.deinit();
    if (ws.shm) |shm| c.wl_shm_destroy(shm);
    ws.keymap.deinit();
    c.wl_proxy_destroy(@ptrCast(@alignCast(ws.compositor.proxy.ptr)));
    c.wl_registry_destroy(ws.registry);
    c.wl_display_disconnect(ws.display);

    persistent.destroy(ws);

    log.info(.platform, "Wayland deinit complete", .{});
}

fn hasDmabufFeedback() bool {
    return ws.dmabuf.name != 0 and ws.dmabuf.version >= dmabuf_feedback_version;
}

pub fn createWindow(config: WindowConfig) !*Window {
    const win = try persistent.create(Window);
    errdefer persistent.destroy(win);
    const scale: u32 = @intCast(@max(ws.output_info.scale, 1));
    win.state = .{
        .width = config.width,
        .height = config.height,
        .surface_width = config.width,
        .surface_height = config.height,
        .floating_width = config.width,
        .floating_height = config.height,
        .scale = scale,
        .events = try .init(persistent),
    };
    errdefer win.state.events.deinit();

    const compositor: *c.wl_compositor = @ptrCast(@alignCast(ws.compositor.proxy.ptr));
    const surface = c.wl_compositor_create_surface(compositor) orelse return error.SurfaceCreateFailed;
    win.state.surface.proxy = .{ .ptr = @ptrCast(surface), .handler = handlers.onSurfaceEvent, .ctx = &win.state };
    win.state.surface.proxy.listen();
    // Without this the compositor would show our scale-times-larger buffer at
    // scale times the size.
    c.wl_surface_set_buffer_scale(surface, @intCast(scale));

    if (hasDmabufFeedback()) {
        const dmabuf_ptr: *c.zwp_linux_dmabuf_v1 = @ptrCast(@alignCast(ws.dmabuf.proxy.ptr));
        const feedback_raw = c.zwp_linux_dmabuf_v1_get_surface_feedback(dmabuf_ptr, surface) orelse return error.DmabufFeedbackFailed;
        win.state.dmabuf_feedback = .{
            .ptr = @ptrCast(feedback_raw),
            .handler = handlers.onZwpLInuxDmabufFeedback,
            .ctx = ws,
        };
        win.state.dmabuf_feedback.?.listen();
        _ = c.wl_display_roundtrip(ws.display); // receive dmabuf feedback → populates ws.dmafeedback.target_device
    }

    if (ws.cursor == null) {
        if (ws.shm) |shm| ws.cursor = .init(shm, compositor, scale);
    }

    const frame = c.libdecor_decorate(ws.decor, surface, &handlers.frame_interface, &win.state) orelse
        return error.LibdecorFrameFailed;
    win.state.frame = frame;

    const title_z = try persistent.dupeSentinel(u8, config.title, 0);
    defer persistent.free(title_z);
    c.libdecor_frame_set_title(frame, title_z.ptr);
    c.libdecor_frame_set_app_id(frame, title_z.ptr);

    if (config.fullscreen) c.libdecor_frame_set_fullscreen(frame, null);
    if (!config.resizable) {
        c.libdecor_frame_unset_capabilities(frame, c.LIBDECOR_ACTION_RESIZE);
        c.libdecor_frame_set_min_content_size(frame, @intCast(config.width), @intCast(config.height));
        c.libdecor_frame_set_max_content_size(frame, @intCast(config.width), @intCast(config.height));
    }

    // Nothing may be drawn before the compositor has answered with a size. A size
    // other than ours is queued as a WindowResize.
    c.libdecor_frame_map(frame);
    while (!win.state.configured) {
        if (c.libdecor_dispatch(ws.decor, -1) < 0) return error.WaylandConnectionLost;
    }

    win.handle = .{
        .display = @ptrCast(ws.display),
        .surface = win.state.surface.proxy.ptr,
        .drm_device = ws.dmafeedback.target_device,
    };

    active_window = win;
    ws.active_window = &win.state;

    return win;
}

pub fn pollNextEvent() ?Event {
    const win = active_window orelse return null;
    if (win.state.events.popFront()) |event| return event;
    pumpDisplay();
    return win.state.events.popFront();
}

/// Read and dispatch whatever has arrived, without ever blocking. The Vulkan
/// driver reads the same socket on its own queue, so data being ready doesn't
/// mean any of it is ours: wl_display_dispatch could wait forever here.
fn pumpDisplay() void {
    const win = active_window orelse return;
    const result = c.libdecor_dispatch(ws.decor, 0); // also runs its title bar plugin

    // The connection is gone, and with it the window.
    if (result < 0 or c.wl_display_get_error(ws.display) != 0) win.state.should_close = true;

    if (ws.keymap.nextRepeat()) |cp|
        win.state.events.push(.{ .TextInput = .{ .codepoint = cp } });
}

pub fn waitEvent() Event {
    _ = c.wl_display_dispatch(ws.display);
    return (active_window orelse return .NullEvent).state.events.popFront() orelse .NullEvent;
}

pub fn setMouseCursorVisible(window: *Window, visible: bool) void {
    _ = window;
    _ = visible;
}

pub fn setMouseCursorLocked(window: *Window, locked: bool) void {
    _ = window;
    _ = locked;
}

pub fn getNativeWindowHandle(window: *Window) *anyopaque {
    return &window.handle;
}

pub fn getWindowSize(window: *Window) plat.WindowSize {
    return .{ .width = window.state.width, .height = window.state.height };
}

pub fn getWindowScaleFactor(window: *Window) f32 {
    return @floatFromInt(window.state.scale);
}

pub fn getDisplays(allocator: std.mem.Allocator) ![]DisplayInfo {
    const displays = try allocator.alloc(DisplayInfo, 1);
    displays[0] = .{
        .name = "Wayland Output",
        .width = @intCast(ws.output_info.width),
        .height = @intCast(ws.output_info.height),
        .refresh_rate = @intCast(@divTrunc(ws.output_info.refresh, 1000)),
        .is_primary = true,
    };
    return displays;
}

pub fn getClipboardText(allocator: std.mem.Allocator) ![]const u8 {
    _ = allocator;
    return error.NotImplemented;
}

pub fn setClipboardText(text: []const u8) !void {
    _ = text;
    return error.NotImplemented;
}

pub fn getCapabilities() Capabilities {
    return .{
        .has_vulkan = true,
        .has_opengl = false,
        .has_metal = false,
        .has_file_dialogs = false,
        .has_clipboard = false,
    };
}
