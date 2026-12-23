const std = @import("std");
const Color = @import("Color.zig").Color;

pub const Hex = struct {
    pub const ParseError = error{ BadLength, BadDigit };

    pub fn parse(text: []const u8) ParseError!Color {
        const s = if (text.len > 0 and text[0] == '#') text[1..] else text;

        if (s.len != 6 and s.len != 8) return ParseError.BadLength;

        var b: [4]u8 = .{ 0, 0, 0, 255 };

        for (0..s.len / 2) |i| {
            const hi = std.fmt.charToDigit(
                s[2 * i],
                16,
            ) catch return ParseError.BadDigit;
            const lo = std.fmt.charToDigit(
                s[2 * i + 1],
                16,
            ) catch return ParseError.BadDigit;

            b[i] = hi * 16 + lo;
        }

        return Color.initRgba(b[0], b[1], b[2], b[3]);
    }

    pub fn format(c: Color) [6]u8 {
        var out: [6]u8 = undefined;

        _ = std.fmt.bufPrint(
            &out,
            "{x:0>2}{x:0>2}{x:0>2}",
            .{ c.rgba.r, c.rgba.g, c.rgba.b },
        ) catch unreachable;

        return out;
    }
};

fn rgba(c: Color) [4]u8 {
    return .{ c.rgba.r, c.rgba.g, c.rgba.b, c.rgba.a };
}

test "Hex.parse accepts every form and rejects the rest" {
    for ([_][]const u8{ "12141c", "#12141C", "12141cff" }) |text| {
        try std.testing.expectEqual([4]u8{ 18, 20, 28, 255 }, rgba(try Hex.parse(text)));
    }

    // 8 digits with a 00 red byte is still RRGGBBAA (the case Color.initFromU32Hex gets wrong)
    try std.testing.expectEqual([4]u8{ 0, 0, 255, 128 }, rgba(try Hex.parse("0000ff80")));

    try std.testing.expectError(error.BadLength, Hex.parse("12141"));
    // std.fmt.parseInt would accept the '+'
    try std.testing.expectError(error.BadDigit, Hex.parse("12+41c"));
}

test "Hex.format round-trips Hex.parse as lowercase rrggbb" {
    try std.testing.expectEqualStrings("12141c", &Hex.format(try Hex.parse("12141C")));
}
