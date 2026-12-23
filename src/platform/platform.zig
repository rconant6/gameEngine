const std = @import("std");
const Allocator = std.mem.Allocator;
const builtin = @import("builtin");
const id = @import("InputDevice.zig");
pub const InputDevice = id.InputDevice;
pub const Keyboard = id.Keyboard;
pub const KeyCode = id.KeyCode;
pub const KeyModifiers = id.KeyModifiers;
pub const Mouse = id.Mouse;
pub const MouseButton = id.MouseButton;
pub const MouseData = id.MouseData;
pub const TextBuffer = id.TextBuffer;
pub const Window = PlatformImpl.Window;
const math = @import("math");
const V2 = math.V2;
const V2I = math.V2I;
// Internal use only - used by platform implementations
pub const mapToGameKeyCode = id.mapToGameKeyCode;
pub const mapToGameMouseButton = id.mapToGameMouseButton;

// Input system
pub const Input = @import("Input.zig");

// Monotonic clock for frame timing — std.time.Timer was removed in 0.16, so we
// read the OS monotonic clock directly. Windows uses QueryPerformanceCounter;
// macOS/Linux share the POSIX clock_gettime path. Never goes backwards, so it's
// safe to diff for a frame delta.
pub fn monotonicNanos() u64 {
    switch (builtin.os.tag) {
        .windows => {
            const w = std.os.windows;
            const freq = w.QueryPerformanceFrequency();
            const count = w.QueryPerformanceCounter();
            return @intCast((@as(u128, count) * std.time.ns_per_s) / freq);
        },
        else => {
            var ts: std.c.timespec = undefined;
            _ = std.c.clock_gettime(std.c.CLOCK.MONOTONIC, &ts);
            return @as(u64, @intCast(ts.sec)) * std.time.ns_per_s + @as(u64, @intCast(ts.nsec));
        },
    }
}

// Shared input state — owned here, updated by pollEvent().
var keyboard_state: Keyboard = .{};
var text_state: TextBuffer = .{};
var mouse_state: Mouse = .{
    .buttons = InputDevice(MouseButton){},
};

const PlatformImpl = switch (builtin.os.tag) {
    .macos => @import("macos.zig"),
    .linux => @import("linux.zig"),
    .windows => @import("windows.zig"),
    else => @compileError("Unsupported platform: " ++ @tagName(builtin.os.tag)),
};

pub const Capabilities = struct {
    has_vulkan: bool,
    has_opengl: bool,
    has_metal: bool,
    has_file_dialogs: bool,
    has_clipboard: bool,
};

pub const DisplayInfo = struct {
    name: []const u8,
    width: u32,
    height: u32,
    refresh_rate: u32,
    is_primary: bool,
};

pub const WindowConfig = struct {
    title: []const u8,
    width: u32,
    height: u32,
    resizable: bool = false,
    vsync: bool = true,
    fullscreen: bool = false,
};

pub fn getKeyboard() *const Keyboard {
    return &keyboard_state;
}
pub fn getText() *const TextBuffer {
    return &text_state;
}
pub fn getMouse() *const Mouse {
    return &mouse_state;
}
pub fn clearInputStates() void {
    keyboard_state.clearFrameStates();
    text_state.clear();
    mouse_state.clearState();
}

pub const Event = union(enum) {
    NullEvent,
    WindowClose,
    WindowFocusGained,
    WindowFocusLost,

    // Physical pixels: what the renderer draws into, not the app's logical size.
    WindowResize: struct {
        width: u32,
        height: u32,
    },

    KeyPress: struct {
        key: KeyCode,
        modifiers: KeyModifiers,
    },

    KeyRelease: struct {
        key: KeyCode,
        modifiers: KeyModifiers,
    },

    TextInput: struct {
        codepoint: u21,
    },

    MouseButtonPress: struct {
        button: MouseButton,
        x: i32,
        y: i32,
    },

    MouseButtonRelease: struct {
        button: MouseButton,
        x: i32,
        y: i32,
    },

    MouseMove: struct {
        x: i32,
        y: i32,
        delta_x: i32,
        delta_y: i32,
    },

    MouseWheel: struct {
        delta_x: f32,
        delta_y: f32,
    },
};

pub fn init(
    p_gpa: Allocator,
    io: std.Io,
    env: *std.process.Environ.Map,
) !void {
    return PlatformImpl.init(p_gpa, io, env);
}
pub fn deinit() void {
    PlatformImpl.deinit();
}
pub fn createWindow(config: WindowConfig) !*Window {
    return try PlatformImpl.createWindow(config);
}

// Drains one OS event, updates shared input state, and returns the event.
// Callers should loop until null to process the full frame queue.
pub fn pollEvent() ?Event {
    const event = PlatformImpl.pollNextEvent() orelse return null;
    applyEventToState(event);
    return event;
}
pub fn waitEvent() Event {
    return PlatformImpl.waitEvent();
}

fn applyEventToState(event: Event) void {
    switch (event) {
        .KeyPress => |e| keyboard_state.updateState(e.key, true),
        .KeyRelease => |e| keyboard_state.updateState(e.key, false),
        .TextInput => |e| text_state.push(e.codepoint),
        .MouseButtonPress => |e| mouse_state.buttons.updateState(e.button, true),
        .MouseButtonRelease => |e| mouse_state.buttons.updateState(e.button, false),
        .MouseMove => |e| {
            const pos = V2{ .x = @floatFromInt(e.x), .y = @floatFromInt(e.y) };
            mouse_state.updateAnalogState(pos, .ZERO);
        },
        .MouseWheel => |e| {
            mouse_state.scroll_delta = mouse_state.scroll_delta.add(.{ .x = e.delta_x, .y = e.delta_y });
        },
        else => {},
    }
}

pub fn isKeyDown(window: *Window, key: KeyCode) bool {
    _ = window;
    return keyboard_state.isDown(key);
}

pub fn getMousePosition(window: *Window) V2I {
    _ = window;
    return .{
        .x = @intFromFloat(mouse_state.position.x),
        .y = @intFromFloat(mouse_state.position.y),
    };
}

pub fn isMouseButtonDown(window: *Window, button: MouseButton) bool {
    _ = window;
    return mouse_state.buttons.isDown(button);
}

pub fn setMouseCursorVisible(window: *Window, visible: bool) void {
    PlatformImpl.setMouseCursorVisible(window, visible);
}

pub fn setMouseCursorLocked(window: *Window, locked: bool) void {
    PlatformImpl.setMouseCursorLocked(window, locked);
}

pub fn getTime() f64 {
    return @floatFromInt(std.time.milliTimestamp());
    // return PlatformImpl.getTime();
}

pub fn sleep(seconds: f64) void {
    std.time.sleep(@intFromFloat(seconds * std.time.ns_per_s));
    // PlatformImpl.sleep(seconds);
}

pub fn getNativeWindowHandle(window: *Window) *anyopaque {
    return PlatformImpl.getNativeWindowHandle(window);
}

pub fn getDisplays(p_gpa: Allocator) ![]DisplayInfo {
    return PlatformImpl.getDisplays(p_gpa);
}

pub const WindowSize = struct { width: u32, height: u32 };

pub fn getWindowSize(window: *Window) WindowSize {
    return PlatformImpl.getWindowSize(window);
}

pub fn getWindowScaleFactor(window: *Window) f32 {
    return PlatformImpl.getWindowScaleFactor(window);
}

pub fn getClipboardText(p_gpa: Allocator) ![]const u8 {
    return PlatformImpl.getClipboardText(p_gpa);
}

pub fn setClipboardText(text: []const u8) !void {
    return PlatformImpl.setClipboardText(text);
}

pub fn openFileDialog(
    p_gpa: Allocator,
    title: []const u8,
    filters: []const []const u8,
) ?[]const u8 {
    if (@hasDecl(PlatformImpl, "openFileDialog")) {
        return PlatformImpl.openFileDialog(p_gpa, title, filters);
    }
    return null;
}

pub fn saveFileDialog(
    p_gpa: Allocator,
    title: []const u8,
    default_name: []const u8,
) ?[]const u8 {
    if (@hasDecl(PlatformImpl, "saveFileDialog")) {
        return PlatformImpl.saveFileDialog(p_gpa, title, default_name);
    }
    return null;
}

pub fn getCapabilities() Capabilities {
    return PlatformImpl.getCapabilities();
}

pub fn getPlatformName() []const u8 {
    return switch (builtin.os.tag) {
        .macos => "macOS",
        .linux => "Linux",
        .windows => "Windows",
        else => "Unknown",
    };
}
