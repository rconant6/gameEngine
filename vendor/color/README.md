# color

A Zig color library: one `Color` type that keeps sRGB, HSV and linear-light
views in sync, a named-color library you can search, and generators for
palettes, gradients and harmonies.

It is used by [chroma](../chroma) and by the game engine it came from.

Requires Zig 0.17.

## Using it

Add it as a path dependency in your `build.zig.zon`:

```zig
.dependencies = .{
    .color = .{ .path = "../color" },
},
```

and import the module in `build.zig`:

```zig
const color = b.dependency("color", .{
    .target = target,
    .optimize = optimize,
}).module("color");

exe.root_module.addImport("color", color);
```

A path dependency resolves live from disk, so edits here show up in the
dependent's next build with no fetch. For a pinned snapshot, switch to a
hashed package with `zig fetch --save`.

## Example

```zig
const color = @import("color");
const Color = color.Color;

const fg = Color.initFromHex("#b3b9c6");
const bg = Color.initRgba(0x12, 0x14, 0x1c, 255);

const ratio = fg.contrastRatio(bg); // WCAG contrast, ≈ 9.34
const mid = fg.mix(bg, 0.5, .oklab); // perceptually even blend
const hue = bg.hue(); // .blue

const nearest = color.generators.closest(bg); // nearest named color
_ = nearest.name; // "SLATE_900"

const ramp = color.generators.gradient(fg, bg, 5); // [5]Color
```

## What's in it

| Export | What it is |
|---|---|
| `Color` | The color type. Stores `rgba` (canonical), `hsva` and `lin` (linear light, where the math happens); every constructor rebuilds all three, so they can't drift. Constructors: `initRgba`, `initRgbaF`, `initHsva`, `initFromHex` (comptime string), `initFromU32Hex`. Operations: `mix` (in `.srgb`, `.linear`, `.oklab` or `.hsv`), `blend`, `lighten`/`darken`, `saturate`/`desaturate`, `hueShift`, harmonies, `luminance`, `contrastRatio`, `distance`, and `with*` setters. |
| `Colors` | 1800+ named color constants (`Colors.RED`, `Colors.SLATE_900`, …). |
| `ColorLibrary` | Comptime-built index over `Colors`: `getAllColors`, lookups by `Hue`/`Tone`/`Saturation`/`Temperature`, `findByName`, `findByColor`. |
| `generators` | Nearest-name search (`closest`, `closestInHue`, `snap`, …), harmonies, and comptime-sized ramps (`gradient`, `tints`, `shades`, `tones`, `monochromatic`). |
| `math` | `Rgba`, `Hsva` and the conversions between them. |
| `Hue`, `Tone`, `Saturation`, `Temperature`, `Family`, `TaggedColor` | HSV-based classification of a color, and a color tagged with its name and classes. |

Text input with an unknown digit count should not go through
`initFromU32Hex`: once a hex string is a `u32`, `#00GGBBAA` and `#GGBBAA` look
the same.

## Layout

```
src/color.zig          public interface (re-exports)
src/color/Color.zig    the Color type
src/color/Colors.zig   named constants
src/color/library.zig  ColorLibrary
src/color/generators.zig
src/color/types.zig    Hue, Tone, Saturation, Temperature, TaggedColor
src/color/math.zig     Rgba, Hsva, conversions
src/color_test.zig     compile-everything test and measured-value checks
```

## Testing

```sh
zig build test
```

This runs the tests reachable from `src/color.zig` and `src/color_test.zig`.
The latter forces every public declaration to compile (Zig only analyzes what
is used) and checks a set of measured values, so a behavior change shows up as a
failure.

## Origin

Moved out of the game engine (commit `3bc0f74`, `src/visual/color`), with one
edit for Zig 0.17: `library.zig` uses `@typeInfo(..).@"struct".decl_names`.
