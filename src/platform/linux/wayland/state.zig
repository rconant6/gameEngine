const c = @import("c.zig").c;
const std = @import("std");
const Allocator = std.mem.Allocator;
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
const wire = @import("proxy.zig");
const plat = @import("../../platform.zig");
const Event = plat.Event;

pub fn BoundObject(comptime T: type) type {
    return struct {
        name: u32 = 0, // 0 = the compositor does not offer it
        version: u32 = 0,
        proxy: wire.Proxy(T) = undefined,
    };
}

pub const OutputInfo = struct {
    width: i32 = 0,
    height: i32 = 0,
    refresh: i32 = 0,
    scale: i32 = 0,
};

pub const DmabufFeedback = struct {
    // Resolved feedback — populated after the done event
    main_device: u64 = 0,
    target_device: u64 = 0,

    // Transient state accumulated across a single tranche
    current_tranche_device: u64 = 0,
    current_tranche_flags: u32 = 0,
    has_scanout_tranche: bool = false,
};

pub const WaylandState = struct {
    // raw c pointers
    display: *c.wl_display,
    registry: *c.wl_registry,
    registry_proxy: wire.Proxy(WlRegistry) = undefined,
    // proxies hold the pointer
    compositor: BoundObject(WlCompositor) = .{},
    dmabuf: BoundObject(ZwpLinuxDmabuf) = .{},
    xdg_wm_base: BoundObject(XdgWmBase) = .{},
    seat: BoundObject(WlSeat) = .{},
    output: BoundObject(WlOutput) = .{},
    keyboard: BoundObject(WlKeyboard) = .{},
    pointer: BoundObject(WlPointer) = .{},

    has_pointer: bool = false,
    has_keyboard: bool = false,
    mouse_x: i32 = 0,
    mouse_y: i32 = 0,
    output_info: OutputInfo = .{},
    dmafeedback: DmabufFeedback = .{},
    active_window: ?*WindowState = null,
};

pub const WindowState = struct {
    surface: BoundObject(WlSurface) = .{},
    xdg_surface: BoundObject(XdgSurface) = .{},
    xdg_toplevel: BoundObject(XdgToplevel) = .{},
    dmabuf_feedback: ?wire.Proxy(ZwpLinuxDmabufFeedback) = null,

    should_close: bool = false,
    // The size the app asked for and lays out in. It never changes: like the Mac
    // window, a resize stretches the picture.
    width: u32,
    height: u32,
    // The size the compositor gave us, in its units (physical pixels / scale).
    surface_width: u32,
    surface_height: u32,
    // Proposed by xdg_toplevel, applied when xdg_surface confirms the batch.
    pending_width: u32 = 0,
    pending_height: u32 = 0,
    scale: u32 = 1,
    events: EventRingBuffer,

    /// Surface coordinates (what the pointer reports) -> app coordinates.
    pub fn toLogical(self: *const WindowState, x: f32, y: f32) struct { i32, i32 } {
        return .{
            @intFromFloat(x * ratio(self.width, self.surface_width)),
            @intFromFloat(y * ratio(self.height, self.surface_height)),
        };
    }
    fn ratio(logical: u32, surface: u32) f32 {
        return @as(f32, @floatFromInt(logical)) / @as(f32, @floatFromInt(@max(surface, 1)));
    }

    pub fn pushResize(self: *WindowState) void {
        self.events.push(.{ .WindowResize = .{
            .width = self.surface_width * self.scale,
            .height = self.surface_height * self.scale,
        } });
    }
};

pub const EventRingBuffer = struct {
    alloc: Allocator,
    head: usize = 0,
    tail: usize = 0,
    max: usize = 64,
    data: []Event,

    pub fn init(alloc: Allocator) !EventRingBuffer {
        return .{
            .alloc = alloc,
            .data = try alloc.alloc(Event, 64),
        };
    }

    pub fn deinit(self: *EventRingBuffer) void {
        self.alloc.free(self.data);
    }

    pub fn push(self: *EventRingBuffer, e: Event) void {
        self.data[self.tail % 64] = e;
        self.tail += 1;
    }
    pub fn popFront(self: *EventRingBuffer) ?Event {
        if (self.head == self.tail) return null;
        const event = self.data[self.head % 64];
        self.head += 1;
        return event;
    }
};
