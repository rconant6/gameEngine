const std = @import("std");
const testing = std.testing;

const col = @import("Color.zig");
const Oklch = col.Oklch;
const Color = @import("Color.zig").Color;
const ColorLibrary = @import("library.zig").ColorLibrary;
const Hex = @import("hex.zig").Hex;
const TaggedColor = @import("types.zig").TaggedColor;

/// The closest library anchor to a color, and how far away it is in OKLab.
pub const Near = struct { name: []const u8, delta_e: f32 };

/// ΔE below which a color takes an anchor's name: about one JND ("is it the same color?").
pub const naming_threshold: f32 = 0.02;
/// OKLCh chroma below which a color reads as gray.
pub const neutral_chroma: f32 = 0.02;

/// A color's name, as data. Rendering is a separate step (format), so naming never allocates.
/// Tiers, in the order label tries them: exact → neutral → near → gap.
pub const Label = union(enum) {
    exact: []const u8,
    neutral: u7,
    near: Near,
    gap: []const u8,

    pub fn format(self: Label, w: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .exact => |e| try w.print("● {s}", .{e}),
            .neutral => |d| try w.print("● Neutral-L{d}", .{d}),
            .near => |n| try w.print(
                "~{s} (ΔE {d:.3})",
                .{ n.name, n.delta_e },
            ),
            .gap => |g| try w.print("● {s}", .{g}),
        }
    }
};

/// Word and reference color that defines it
const HueWord = struct { name: []const u8, ref: []const u8 };

/// Oklab L in bands of 0.2
const lightness_words = [5][]const u8{
    "Deep",
    "Dark",
    "Mid",
    "Light",
    "Bright",
};
const chroma_words = [3][]const u8{ "Muted", "Moderate", "Vivid" };
const chroma_edges = [2]f32{ 0.05, 0.10 };
const hue_words = [12]HueWord{
    .{ .name = "Red", .ref = "ff0000" },
    .{ .name = "Orange", .ref = "ff8000" },
    .{ .name = "Amber", .ref = "ffbf00" },
    .{ .name = "Yellow", .ref = "ffff00" },
    .{ .name = "Green", .ref = "00ff00" },
    .{ .name = "Mint", .ref = "3eb489" },
    .{ .name = "Cyan", .ref = "00ffff" },
    .{ .name = "Sky", .ref = "00bfff" },
    .{ .name = "Blue", .ref = "0000ff" },
    .{ .name = "Violet", .ref = "8000ff" },
    .{ .name = "Magenta", .ref = "ff00ff" },
    .{ .name = "Rose", .ref = "ff0080" },
};
/// OKLCh hue of each word's reference color, computed at compile time.
const hue_centers = computeHueCenters();
/// [lightness][chroma][hue] → "Light Vivid Green": 180 static strings, built at compile time.
const gap_names = computeGapNames();

pub fn label(c: Color) Label {
    if (ColorLibrary.findByColor(c)) |ec| return .{
        .exact = ec.name,
    };

    const lch = c.oklch();
    if (lch.c < neutral_chroma) return .{
        .neutral = @intFromFloat(@round(lch.l * 100)),
    };

    const nearest = nearestAnchor(c);
    if (nearest.delta_e < naming_threshold) return .{
        .near = nearest,
    };

    return .{
        .gap = gapName(lch),
    };
}

pub fn nearestAnchor(c: Color) Near {
    const c_lab = c.oklab();
    var min: f32 = std.math.inf(f32);
    const colors = ColorLibrary.getAllColors();
    var closest = colors[0];

    for (colors) |tc| {
        const tc_lab = tc.color.oklab();
        const delta = c_lab.deltaE(tc_lab);
        if (delta < min) {
            min = delta;
            closest = tc;
        }
    }

    return .{
        .name = closest.name,
        .delta_e = min,
    };
}

/// The Perceptual Gap cell for a color: lightness band, chroma band, nearest hue word.
/// Equal L bands are equal steps only because OKLab L is perceptually uniform.
fn gapName(lch: Oklch) []const u8 {
    // @max guards black's L landing a hair below 0; @min caps L = 1.0 at Bright.
    const band: usize = @intFromFloat(@floor(@max(0, lch.l) / 0.2));
    const lightness = @min(lightness_words.len - 1, band);

    var chroma: usize = 0;
    for (chroma_edges) |edge| {
        if (lch.c >= edge) chroma += 1;
    }

    return gap_names[lightness][chroma][hueIndex(lch.h)];
}

/// Index of the hue word whose center is nearest h on the circle (350° and 10° are 20° apart).
/// Ties keep the earlier word.
fn hueIndex(h: f32) usize {
    var best: usize = 0;
    var best_d: f32 = std.math.inf(f32);
    for (hue_centers, 0..) |center, i| {
        const d = @abs(h - center);
        const wrapped = @min(d, 360 - d);
        if (wrapped < best_d) {
            best = i;
            best_d = wrapped;
        }
    }
    return best;
}

fn computeHueCenters() [hue_words.len]f32 {
    @setEvalBranchQuota(5000);
    var centers: [hue_words.len]f32 = undefined;

    inline for (&centers, hue_words) |*cell, h| {
        const c = Hex.parse(h.ref) catch
            @compileError("Bad color hex value (hue_center)");
        const lab = c.oklch();
        cell.* = lab.h;
    }

    return centers;
}

fn computeGapNames() [lightness_words.len][chroma_words.len][hue_words.len][]const u8 {
    var names: [lightness_words.len][chroma_words.len][hue_words.len][]const u8 = undefined;

    for (&names, lightness_words) |*chroma_layer, lw| {
        for (chroma_layer, chroma_words) |*hue_layer, cw| {
            for (hue_layer, hue_words) |*cell, hw| {
                cell.* = lw ++ " " ++ cw ++ " " ++ hw.name;
            }
        }
    }

    return names;
}

// MARK: Tests
fn labelOf(text: []const u8) !Label {
    return label(try Hex.parse(text));
}

test "hue centers are derived from their reference colors" {
    // Measured 2026-10-12. These are checks, not inputs: the table is built from hue_words' refs.
    const measured = [hue_words.len]f32{ 29.2, 53.0, 84.1, 109.8, 142.5, 165.1, 194.8, 231.6, 264.1, 293.9, 328.4, 2.5 };
    for (measured, hue_centers) |want, got| try testing.expectApproxEqAbs(want, got, 0.1);
}

test "each reference color's hue picks its own word" {
    for (hue_words, 0..) |hw, i| {
        const c = try Hex.parse(hw.ref);
        try testing.expectEqual(i, hueIndex(c.oklch().h));
    }
    // 359° is 3.5° from Rose's 2.5° across the wrap, and 30.2° from Red.
    try testing.expectEqualStrings("Rose", hue_words[hueIndex(359.0)].name);
}

test "gap names are lightness, chroma, hue" {
    try testing.expectEqualStrings("Deep Muted Red", gap_names[0][0][0]);
    try testing.expectEqualStrings("Bright Vivid Rose", gap_names[4][2][11]);
}

test "exact: library entries label as themselves" {
    // 221 library colors carry more than one name, so the label may name a twin; the color must match.
    const all = ColorLibrary.getAllColors();
    for ([_]usize{ 0, all.len / 2, all.len - 1 }) |i| {
        const l = label(all[i].color);
        try testing.expect(l == .exact);
        const named = ColorLibrary.findByName(l.exact) orelse return error.TestUnexpectedResult;
        try testing.expect(named.color.eql(all[i].color));
    }
}

test "neutral: a near-gray is named by its lightness" {
    // 12141c's nearest anchor is APOLLO_38, but neutral outranks near.
    const l = try labelOf("12141c");
    try testing.expect(l == .neutral);
    try testing.expectEqual(19, l.neutral);
}

test "near: within the threshold of an anchor" {
    const l = try labelOf("7eb6ff");
    try testing.expect(l == .near);
    try testing.expectEqualStrings("GLACIER_BLUE", l.near.name);
    try testing.expectApproxEqAbs(0.008, l.near.delta_e, 0.001);
}

test "gap: far from every anchor" {
    const l = try labelOf("c2f094");
    try testing.expect(l == .gap);
    try testing.expectEqualStrings("Bright Vivid Green", l.gap);
}

test "naming allocates nothing" {
    // label's only parameter is the Color: there is no allocator to pass.
    const param_types = @typeInfo(@TypeOf(label)).@"fn".param_types;
    try testing.expectEqual(1, param_types.len);
    try testing.expectEqual(Color, param_types[0].?);

    const cases = .{
        .{ "12141c", "● Neutral-L19" },
        .{ "7eb6ff", "~GLACIER_BLUE (ΔE 0.008)" },
        .{ "c2f094", "● Bright Vivid Green" },
    };
    inline for (cases) |case| {
        var buf: [64]u8 = undefined;
        var w: std.Io.Writer = .fixed(&buf);
        try w.print("{f}", .{try labelOf(case[0])});
        try testing.expectEqualStrings(case[1], w.buffered());
    }
}
