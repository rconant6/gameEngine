const std = @import("std");

const color = @import("color");

test "vendored color: every declaration compiles under this Zig" {
    // refAllDecls takes &each pub decl, which forces its body to be compiled.
    // It does not recurse (refAllDeclsRecursive is gone in 0.17), so every namespace and type is listed.
    // Colors is left out: its 1800+ constants blow the 1000-branch comptime quota, and ColorLibrary's
    // comptime tables already read every one of them through @field.
    inline for (.{
        color,
        color.Color,
        color.ColorLibrary,
        color.generators,
        color.math,
        color.math.Rgba,
        color.math.Hsva,
        color.Hue,
        color.Tone,
        color.Saturation,
        color.Temperature,
        color.Family,
        color.TaggedColor,
        color.Oklab,
        color.Oklch,
        color.Hex,
        color.naming,
    }) |T| std.testing.refAllDecls(T);

    // Functions with comptime parameters are only compiled when instantiated, so each is called once.
    const c = color.Color.initRgba(200, 100, 50, 255);
    _ = color.Color.initFromHex("#c86432");
    _ = color.generators.gradient(c, c, 4);
    _ = color.generators.tints(c, 5);
    _ = color.generators.shades(c, 5);
    _ = color.generators.tones(c, 5);
    _ = color.generators.monochromatic(c, 5);

    // Every MixSpace branch. MixSpace isn't re-exported by color.zig, so the tags go in as enum literals.
    inline for (.{ .srgb, .linear, .oklab, .hsv }) |space| _ = c.mix(c, 0.5, space);
}

test "vendored color: the values measured on 2026-10-03 still hold" {
    // Vulpes Halcyon body text on its background. If a re-copy changes behavior, this test notices.
    const fg = color.Color.initRgba(0xb3, 0xb9, 0xc6, 255);
    const bg = color.Color.initRgba(0x12, 0x14, 0x1c, 255);

    try std.testing.expectApproxEqAbs(9.34, fg.contrastRatio(bg), 0.005);
    try std.testing.expectEqual(color.Hue.blue, bg.hue());
    try std.testing.expectEqualStrings("SLATE_900", color.generators.closest(bg).name);
    try std.testing.expect(color.ColorLibrary.findByName("coral_reef") != null);
}

test "Color.apca: the APCA-W3 0.0.98G-4g reference values" {
    const Hex = color.Hex;
    const white = try Hex.parse("ffffff");
    const black = try Hex.parse("000000");
    const gray = try Hex.parse("888888");

    // positive: dark text on light; negative: light text on dark
    try std.testing.expectApproxEqAbs(63.06, gray.apca(white), 0.05);
    try std.testing.expectApproxEqAbs(-68.54, white.apca(gray), 0.05);
    try std.testing.expectApproxEqAbs(106.04, black.apca(white), 0.05);
    try std.testing.expectApproxEqAbs(-107.88, white.apca(black), 0.05);
    try std.testing.expectEqual(0, gray.apca(gray));
}

test "Color.apca: a dark theme's comments score far below a light theme's at a similar WCAG ratio" {
    // Measured 2026-10-13. Vulpes comments (base03) on their backgrounds: WCAG puts both near 3:1.
    const Hex = color.Hex;
    const halcyon_comment = try Hex.parse("5c6580");
    const halcyon_bg = try Hex.parse("12141c");
    const frost_comment = try Hex.parse("7c8a97");
    const frost_bg = try Hex.parse("eef2f6");

    try std.testing.expectApproxEqAbs(-22.08, halcyon_comment.apca(halcyon_bg), 0.05);
    try std.testing.expectApproxEqAbs(54.89, frost_comment.apca(frost_bg), 0.05);
    try std.testing.expectApproxEqAbs(-63.69, (try Hex.parse("b3b9c6")).apca(halcyon_bg), 0.05);
}

/// Largest difference between two colors' r, g and b bytes.
fn maxChannelDiff(a: color.Color, b: color.Color) u8 {
    const da = @max(a.rgba.r, b.rgba.r) - @min(a.rgba.r, b.rgba.r);
    const db = @max(a.rgba.g, b.rgba.g) - @min(a.rgba.g, b.rgba.g);
    const dc = @max(a.rgba.b, b.rgba.b) - @min(a.rgba.b, b.rgba.b);
    return @max(da, db, dc);
}

test "Color.initOklch: every library color survives the round trip through OKLCh" {
    const all = color.ColorLibrary.getAllColors();
    var exact: usize = 0;
    for (all) |tc| {
        const back = color.Color.initOklch(tc.color.oklch());
        const d = maxChannelDiff(tc.color, back);
        try std.testing.expect(d <= 1);
        exact += @intFromBool(d == 0);
    }
    // Stage 6 claim A1: 2249 of 2252 exact. r, g and b only: initOklch is opaque,
    // so eql (which compares alpha too) would miss on the library's translucent colors.
    try std.testing.expect(exact >= 2249);
}

test "Color.initOklch: gamut mapping lowers chroma and keeps L and h" {
    const orange = try color.Hex.parse("e5975b");
    const want = orange.oklch();
    // C + 0.1 is far outside sRGB at this L and h
    const got = color.Color.initOklch(.{ .l = want.l, .c = want.c + 0.1, .h = want.h }).oklch();

    try std.testing.expectApproxEqAbs(want.l, got.l, 0.001);
    const dh = @abs(want.h - got.h);
    try std.testing.expect(@min(dh, 360 - dh) <= 0.05);
    try std.testing.expectApproxEqAbs(0.180, got.c, 0.002);
}

test "Color.initOklch: a color already at the gamut edge comes back unchanged" {
    // 7eb6ff sits on sRGB's edge: any added chroma is mapped straight back off
    const blue = try color.Hex.parse("7eb6ff");
    const lch = blue.oklch();
    const got = color.Color.initOklch(.{ .l = lch.l, .c = lch.c + 0.025, .h = lch.h });

    try std.testing.expectEqualStrings("7eb6ff", &color.Hex.format(got));
}

/// What the file will hold: initOklch, then rebuilt from its 8-bit rgba.
fn stored(lch: color.Oklch) color.Color {
    const c = color.Color.initOklch(lch);
    return color.Color.initRgba(c.rgba.r, c.rgba.g, c.rgba.b, 255);
}

test "Color.lightnessFor: a color that already passes keeps its own L" {
    const bg = try color.Hex.parse("12141c");
    const lch = (try color.Hex.parse("7eb6ff")).oklch();
    try std.testing.expectEqual(lch.l, color.Color.lightnessFor(lch, bg, 3.0).?);
}

test "Color.lightnessFor: the nearest L that passes once stored, and L + 0.001 doesn't" {
    // Halcyon's orange on the inverted (light) background: 2.1:1 as written
    const bg = try color.Hex.parse("eff2ff");
    const lch = (try color.Hex.parse("e5975b")).oklch();
    try std.testing.expect(stored(lch).contrastRatio(bg) < 3.0);

    const l = color.Color.lightnessFor(lch, bg, 3.0).?;
    try std.testing.expect(l < lch.l); // darker, away from a light bg
    try std.testing.expect(stored(.{ .l = l, .c = lch.c, .h = lch.h }).contrastRatio(bg) >= 3.0);
    try std.testing.expect(stored(.{ .l = l + 0.001, .c = lch.c, .h = lch.h }).contrastRatio(bg) < 3.0);
}

test "Color.lightnessFor: null when no L reaches the ratio" {
    // mid grey: black reaches 4.7:1 and white 4.5:1, so nothing reaches 7:1
    const bg = try color.Hex.parse("777777");
    const lch = (try color.Hex.parse("e5975b")).oklch();
    try std.testing.expectEqual(null, color.Color.lightnessFor(lch, bg, 7.0));
}
