# color, vendored

A copy of the `color` package, so the engine builds from a clean clone without a second repository beside it.

- **From:** the color repository, commit `008d72f` ("lightnessFor: solve L for a contrast ratio").
- **What's copied:** `build.zig`, `build.zig.zon`, `README.md` and `src/`, unchanged.
- **Don't edit it here.** Changes go into color first, then come over by copying again.
- **To update:** copy those four again from color's repository, then change the commit above.
- **How it is wired:** build.zig points the `color` module straight at `vendor/color/src/color.zig`.
