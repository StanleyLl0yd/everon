const std = @import("std");

// Experimental size comparison: keep ReleaseSafe checks and use the standard
// fail-fast panic namespace instead of the full diagnostic stack trace.
pub const panic = std.debug.simple_panic;
pub const main = @import("main.zig").main;
