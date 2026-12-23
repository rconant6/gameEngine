const std = @import("std");
const log = @import("debug").log;
const c = @import("c.zig").c;
const plat = @import("../../platform.zig");
const consts = @import("consts.zig");
const faces = @import("interfaces.zig");
const WlCompositor = faces.WlCompositor;
const WlDisplay = faces.WlDisplay;
const WlKeyboard = faces.WlKeyboard;
const WlOutput = faces.WlOutput;
const WlPointer = faces.WlPointer;
const WlRegistry = faces.WlRegistry;
const WlSeat = faces.WlSeat;
const WlSeatCape = faces.WlSeatCape;
const WlSurface = faces.WlSurface;
const XdgSurface = faces.XdgSurface;
const XdgToplevel = faces.XdgToplevel;
const XdgWmBase = faces.XdgWmBase;
const ZwpLinuxDmabuf = faces.ZwpLinuxDmabuf;
const ZwpLinuxDmabufFeedback = faces.ZwpLinuxDmabufFeedback;
const state = @import("state.zig");
const WindowState = state.WindowState;
const WaylandState = state.WaylandState;

// MARK: State Specific Handlers
pub fn onDisplayEvent(event: WlDisplay.Event, ctx: *anyopaque) !void {
    _ = ctx;
    switch (event) {
        .err => |e| {
            log.err(
                .platform,
                "wl_display error: obj: {d} code: {d} msg: {s}",
                .{ e.object_id, e.code, e.msg },
            );
            return error.WaylandProtocolError;
        },
        .delete_id => {},
    }
}

pub fn onRegistryEvent(event: WlRegistry.Event, s_ctx: *anyopaque) !void {
    const ws: *WaylandState = @ptrCast(@alignCast(s_ctx));
    switch (event) {
        .global => |g| {
            log.info(
                .platform,
                "GLOBAL: {d}  {s}  v:{}",
                .{ g.name, g.interface, g.version },
            );
            if (std.mem.eql(u8, g.interface, consts.wl_compositor)) {
                ws.compositor.name = g.name;
                ws.compositor.version = g.version;
            } else if (std.mem.eql(u8, g.interface, consts.xdg_wm_base)) {
                ws.xdg_wm_base.name = g.name;
                ws.xdg_wm_base.version = g.version;
            } else if (std.mem.eql(u8, g.interface, consts.wl_seat)) {
                ws.seat.name = g.name;
                ws.seat.version = g.version;
            } else if (std.mem.eql(u8, g.interface, consts.wl_output)) {
                ws.output.name = g.name;
                ws.output.version = g.version;
            } else if (std.mem.eql(u8, g.interface, consts.zwp_linux_dmabuf_v1)) {
                ws.dmabuf.name = g.name;
                ws.dmabuf.version = g.version;
            }
        },
        .global_remove => {},
    }
}

pub fn onCompositorEvent(_: WlCompositor.Event, _: *anyopaque) !void {}

pub fn onSeatEvent(event: WlSeat.Event, s_ctx: *anyopaque) !void {
    const ws: *WaylandState = @ptrCast(@alignCast(s_ctx));
    switch (event) {
        .capabilities => |cap| {
            log.info(.platform, "Seat capes: {d}", .{cap.capes});
            bindDevices(ws, cap.capes);
        },
        .name => |s| log.info(.platform, "Seat name: {s}", .{s.name}),
    }
}

/// Sent at startup and again whenever a device is plugged in or removed.
fn bindDevices(ws: *WaylandState, capes: u32) void {
    const seat: *c.wl_seat = @ptrCast(@alignCast(ws.seat.proxy.ptr));

    const want_pointer = (capes & WlSeatCape.pointer) != 0;
    if (want_pointer and !ws.has_pointer) {
        if (c.wl_seat_get_pointer(seat)) |raw| {
            ws.pointer.proxy = .{ .ptr = @ptrCast(raw), .handler = onPointerEvent, .ctx = ws };
            ws.pointer.proxy.listen();
            ws.has_pointer = true;
        }
    } else if (!want_pointer and ws.has_pointer) {
        c.wl_pointer_release(@ptrCast(@alignCast(ws.pointer.proxy.ptr)));
        ws.has_pointer = false;
    }

    const want_keyboard = (capes & WlSeatCape.keyboard) != 0;
    if (want_keyboard and !ws.has_keyboard) {
        if (c.wl_seat_get_keyboard(seat)) |raw| {
            ws.keyboard.proxy = .{ .ptr = @ptrCast(raw), .handler = onKeyboardEvent, .ctx = ws };
            ws.keyboard.proxy.listen();
            ws.has_keyboard = true;
        }
    } else if (!want_keyboard and ws.has_keyboard) {
        c.wl_keyboard_release(@ptrCast(@alignCast(ws.keyboard.proxy.ptr)));
        ws.has_keyboard = false;
    }
}

pub fn onOutputEvent(event: WlOutput.Event, s_ctx: *anyopaque) !void {
    const ws: *WaylandState = @ptrCast(@alignCast(s_ctx));
    switch (event) {
        .geometry => |g| {
            log.info(
                .platform,
                "output geometry: {d}x{d} mm, make={s} model={s}",
                .{ g.physical_width, g.physical_height, g.make, g.model },
            );
        },
        .mode => |m| {
            ws.output_info.width = m.width;
            ws.output_info.height = m.height;
            ws.output_info.refresh = m.refresh;
            log.info(
                .platform,
                "output mode: {d}x{d} @ {d}mHz",
                .{ m.width, m.height, m.refresh },
            );
        },
        .scale => |s| {
            ws.output_info.scale = s.scale;
            log.info(.platform, "output scale: {d}", .{ws.output_info.scale});
        },
        .name, .description => {},
        .done => {},
    }
}

pub fn onXdgWmBaseEvent(event: XdgWmBase.Event, s_ctx: *anyopaque) !void {
    const ws: *WaylandState = @ptrCast(@alignCast(s_ctx));
    switch (event) {
        .ping => |p| {
            const xdg_wm_base: *c.xdg_wm_base = @ptrCast(@alignCast(ws.xdg_wm_base.proxy.ptr));
            c.xdg_wm_base_pong(xdg_wm_base, p.serial);
        },
    }
}

pub fn onKeyboardEvent(event: WlKeyboard.Event, s_ctx: *anyopaque) !void {
    const ws: *WaylandState = @ptrCast(@alignCast(s_ctx));
    switch (event) {
        .key => |k| {
            const win = ws.active_window orelse return;
            const key = plat.mapToGameKeyCode(@intCast(k.key));
            if (key == .Unused) return;
            if (k.state != 0) {
                win.events.push(.{ .KeyPress = .{ .key = key, .modifiers = .{} } });
            } else {
                win.events.push(.{ .KeyRelease = .{ .key = key, .modifiers = .{} } });
            }
        },
        else => {},
    }
}

pub fn onPointerEvent(event: WlPointer.Event, s_ctx: *anyopaque) !void {
    const ws: *WaylandState = @ptrCast(@alignCast(s_ctx));
    switch (event) {
        .enter => |ent| {
            const win = ws.active_window orelse return;
            ws.mouse_x, ws.mouse_y = win.toLogical(ent.surface_x.toF32(), ent.surface_y.toF32());
        },
        .leave => {},
        .motion => |m| {
            const win = ws.active_window orelse return;
            const new_x, const new_y = win.toLogical(m.surface_x.toF32(), m.surface_y.toF32());
            win.events.push(.{ .MouseMove = .{
                .x = new_x,
                .y = new_y,
                .delta_x = new_x - ws.mouse_x,
                .delta_y = new_y - ws.mouse_y,
            } });
            ws.mouse_x = new_x;
            ws.mouse_y = new_y;
        },
        .button => |b| {
            const win = ws.active_window orelse return;
            // Linux evdev button codes: BTN_LEFT=272 BTN_RIGHT=273 BTN_MIDDLE=274
            const game_button: plat.MouseButton = switch (b.button) {
                272 => .Left,
                273 => .Right,
                274 => .Middle,
                275 => .Extra1,
                276 => .Extra2,
                else => return,
            };
            if (b.state != 0) {
                win.events.push(.{ .MouseButtonPress = .{
                    .button = game_button,
                    .x = ws.mouse_x,
                    .y = ws.mouse_y,
                } });
            } else {
                win.events.push(.{ .MouseButtonRelease = .{
                    .button = game_button,
                    .x = ws.mouse_x,
                    .y = ws.mouse_y,
                } });
            }
        },
        .axis => |a| {
            const win = ws.active_window orelse return;
            // Normalize: compositors typically send ~10.0 per scroll notch.
            // Invert vertical so scroll-up = positive y.
            const delta = a.value.toF32() / 10.0;
            win.events.push(.{ .MouseWheel = switch (a.axis) {
                0 => .{ .delta_x = 0.0, .delta_y = -delta },
                1 => .{ .delta_x = delta, .delta_y = 0.0 },
                else => return,
            } });
        },
        .frame, .axis_source, .axis_stop, .axis_discrete, .axis_value120, .axis_relative_direction => {},
    }
}

// MARK: Adding linux DMA-BUF support
pub fn onZwpLinuxDmabuf(_: ZwpLinuxDmabuf.Event, _: *anyopaque) !void {}

pub fn onZwpLInuxDmabufFeedback(event: ZwpLinuxDmabufFeedback.Event, s_ctx: *anyopaque) !void {
    const ws: *WaylandState = @ptrCast(@alignCast(s_ctx));
    switch (event) {
        // Formats are Vulkan's business. We own the fd, so close it.
        .format_table => |ft| _ = std.c.close(ft.fd),
        .main_device => |md| {
            ws.dmafeedback.main_device = std.mem.readInt(u64, md.device.data[0..8], .little);
            log.info(.platform, "DmaBuf main device: {d}", .{ws.dmafeedback.main_device});
        },
        .tranche_target_device => |td| {
            ws.dmafeedback.current_tranche_device = std.mem.readInt(u64, td.device.data[0..8], .little);
        },
        .tranche_flags => |tf| {
            ws.dmafeedback.current_tranche_flags = tf.flags;
        },
        .tranche_formats => {}, // format/modifier done inside vulkan
        .tranche_done => {
            const is_scanout = (ws.dmafeedback.current_tranche_flags & 1) != 0;
            if (!ws.dmafeedback.has_scanout_tranche or is_scanout) {
                ws.dmafeedback.target_device = ws.dmafeedback.current_tranche_device;
                if (is_scanout) ws.dmafeedback.has_scanout_tranche = true;
            }
            ws.dmafeedback.current_tranche_device = 0;
            ws.dmafeedback.current_tranche_flags = 0;
        },
        .done => {
            log.info(.platform, "DmaBuf feedback done, target device: {d}", .{ws.dmafeedback.target_device});
        },
    }
}

// MARK: Window Specific Handlers
pub fn onSurfaceEvent(_: WlSurface.Event, _: *anyopaque) !void {
    // enter/leave say which output we are on. Scale is read from the output once,
    // in createWindow. Never commit here: the renderer's present does that, and a
    // commit in between would pair an acked size with an old-sized buffer.
}

pub fn onXdgToplevelEvent(event: XdgToplevel.Event, w_ctx: *anyopaque) !void {
    const win: *WindowState = @ptrCast(@alignCast(w_ctx));
    switch (event) {
        .close => win.should_close = true,
        // 0 means "you choose".
        .configure => |cfg| {
            win.pending_width = if (cfg.width > 0) @intCast(cfg.width) else win.surface_width;
            win.pending_height = if (cfg.height > 0) @intCast(cfg.height) else win.surface_height;
        },
        .configure_bounds, .wm_capabilites => {},
    }
}

pub fn onXdgSurfaceEvent(event: XdgSurface.Event, w_ctx: *anyopaque) !void {
    const win: *WindowState = @ptrCast(@alignCast(w_ctx));
    switch (event) {
        .configure => |cfg| {
            const xdg_surface: *c.xdg_surface = @ptrCast(@alignCast(win.xdg_surface.proxy.ptr));
            c.xdg_surface_ack_configure(xdg_surface, cfg.serial);

            if (win.pending_width == 0 or win.pending_height == 0) return;
            if (win.pending_width == win.surface_width and
                win.pending_height == win.surface_height) return;
            win.surface_width = win.pending_width;
            win.surface_height = win.pending_height;
            win.pushResize();
        },
    }
}
