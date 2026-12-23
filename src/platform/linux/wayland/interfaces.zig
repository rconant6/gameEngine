//! Re-export hub for all Wayland protocol interface types.

const wl = @import("wl.zig");
pub const WlArray = wl.WlArray;
pub const WlCompositor = wl.WlCompositor;
pub const WlDisplay = wl.WlDisplay;
pub const WlFixed = wl.WlFixed;
pub const WlKeyboard = wl.WlKeyboard;
pub const WlObjectId = wl.WlObjectId;
pub const WlOutput = wl.WlOutput;
pub const WlPointer = wl.WlPointer;
pub const WlRegistry = wl.WlRegistry;
pub const WlSeat = wl.WlSeat;
pub const WlSeatCape = wl.WlSeatCape;
pub const WlSurface = wl.WlSurface;

const zwp = @import("zwp.zig");
pub const ZwpLinuxDmabuf = zwp.ZwpLinuxDmabuf_v1;
pub const ZwpLinuxBufferParams = zwp.ZwpLinuxBufferParams_v1;
pub const ZwpLinuxDmabufFeedback = zwp.ZwpLinuxDmabufFeedback_v1;
