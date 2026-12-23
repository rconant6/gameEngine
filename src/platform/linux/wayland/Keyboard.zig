//! Turns raw key codes into typed text using the user's own keyboard layout.
//! Keys (KeyPress/KeyRelease) are physical; this only feeds TextInput.
const std = @import("std");
const log = @import("debug").log;
const c = @import("c.zig").c;

const Self = @This();

/// Linux key codes sit 8 below XKB's, for reasons that go back to X11.
const xkb_offset = 8;

context: ?*c.xkb_context = null,
keymap: ?*c.xkb_keymap = null,
state: ?*c.xkb_state = null,

/// Keys held down, so they can be released when the window loses focus.
held: std.StaticBitSet(256) = .empty,

// Wayland leaves key repeat to the client.
repeat_rate: u32 = 25, // per second, 0 = off
repeat_delay_ms: u32 = 600,
repeat_key: ?u32 = null,
repeat_at_ms: i64 = 0,

pub fn deinit(self: *Self) void {
    if (self.state) |s| c.xkb_state_unref(s);
    if (self.keymap) |k| c.xkb_keymap_unref(k);
    if (self.context) |x| c.xkb_context_unref(x);
    self.* = .{};
}

/// The compositor sends the layout as text in a shared memory file. Closes `fd`.
pub fn load(self: *Self, format: u32, fd: i32, size: u32) void {
    defer _ = std.c.close(fd);
    if (format != c.WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1 or size == 0) return;

    const bytes = std.posix.mmap(null, size, .{ .READ = true }, .{ .TYPE = .PRIVATE }, fd, 0) catch |err| {
        log.err(.platform, "Keymap mmap failed: {t}", .{err});
        return;
    };
    defer std.posix.munmap(bytes);

    if (self.context == null) self.context = c.xkb_context_new(c.XKB_CONTEXT_NO_FLAGS);
    const context = self.context orelse return;
    const keymap = c.xkb_keymap_new_from_buffer(
        context,
        bytes.ptr,
        std.mem.indexOfScalar(u8, bytes, 0) orelse bytes.len,
        c.XKB_KEYMAP_FORMAT_TEXT_V1,
        c.XKB_KEYMAP_COMPILE_NO_FLAGS,
    ) orelse {
        log.err(.platform, "Keymap didn't compile; typing is off", .{});
        return;
    };
    const state = c.xkb_state_new(keymap) orelse {
        c.xkb_keymap_unref(keymap);
        return;
    };
    if (self.state) |old| c.xkb_state_unref(old);
    if (self.keymap) |old| c.xkb_keymap_unref(old);
    self.keymap = keymap;
    self.state = state;
}

pub fn setModifiers(self: *Self, depressed: u32, latched: u32, locked: u32, group: u32) void {
    const state = self.state orelse return;
    _ = c.xkb_state_update_mask(state, depressed, latched, locked, 0, 0, group);
}

/// The character `key` types right now, or null for shortcuts and non-text keys.
pub fn text(self: *const Self, key: u32) ?u21 {
    const state = self.state orelse return null;
    // Alt+x and Super+x are shortcuts. Ctrl+x comes out as a control character.
    for ([_][*:0]const u8{ c.XKB_MOD_NAME_ALT, c.XKB_MOD_NAME_LOGO }) |mod| {
        if (c.xkb_state_mod_name_is_active(state, mod, c.XKB_STATE_MODS_EFFECTIVE) > 0) return null;
    }
    const codepoint = c.xkb_state_key_get_utf32(state, key + xkb_offset);
    if (codepoint < 0x20 or codepoint == 0x7F or codepoint > 0x10FFFF) return null;
    return @intCast(codepoint);
}

pub fn press(self: *Self, key: u32) void {
    if (key < self.held.capacity()) self.held.set(key);
    const keymap = self.keymap orelse return;
    if (self.repeat_rate == 0 or c.xkb_keymap_key_repeats(keymap, key + xkb_offset) == 0) return;
    self.repeat_key = key;
    self.repeat_at_ms = nowMs() + self.repeat_delay_ms;
}

pub fn release(self: *Self, key: u32) void {
    if (key < self.held.capacity()) self.held.unset(key);
    if (self.repeat_key == key) self.repeat_key = null;
}

/// The next repeated character, if one is due.
pub fn nextRepeat(self: *Self) ?u21 {
    const key = self.repeat_key orelse return null;
    const now = nowMs();
    if (now < self.repeat_at_ms) return null;
    // Counted from now, so a long frame doesn't come out as a burst.
    self.repeat_at_ms = now + 1000 / @max(self.repeat_rate, 1);
    return self.text(key);
}

fn nowMs() i64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(i64, ts.sec) * 1000 + @divTrunc(@as(i64, ts.nsec), 1_000_000);
}
