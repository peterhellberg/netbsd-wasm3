// wex.zig — shared bindings and helpers for wex carts.
// Import with: const wex = @import("wex.zig");

// ---- Display ----
pub const WIDTH = 320;
pub const HEIGHT = 180;

pub extern fn cls(color: i32) void;
pub extern fn pset(x: i32, y: i32, color: i32) void;
pub extern fn rect(x: i32, y: i32, w: i32, h: i32, color: i32) void;
pub extern fn circ(x: i32, y: i32, r: i32, color: i32) void;
pub extern fn line(x0: i32, y0: i32, x1: i32, y1: i32, color: i32) void;
pub extern fn tri(x1: i32, y1: i32, x2: i32, y2: i32, x3: i32, y3: i32, color: i32) void;
pub extern fn blit(data: [*]const u8, x: i32, y: i32, w: i32, h: i32, key: i32) void;
pub extern fn pal(index: i32, rgb: i32) void;
pub extern fn text(s: [*:0]const u8, x: i32, y: i32, color: i32) void;

// ---- Input ----
pub extern fn btn(button: i32) i32;
pub extern fn btnp(button: i32) i32;
pub extern fn mx() i32;
pub extern fn my() i32;
pub extern fn mbtn(button: i32) i32;

// ---- Buttons ----
pub const LEFT: i32 = 0;
pub const RIGHT: i32 = 1;
pub const UP: i32 = 2;
pub const DOWN: i32 = 3;
pub const Z: i32 = 4;
pub const X: i32 = 5;

// ---- RNG ----
// Small LCG; carts may seed it from boot().
var seed: u32 = 0x1234_5678;

pub fn srand(s: u32) void {
    seed = s;
}

pub fn rnd() u32 {
    seed = seed *% 1664525 +% 1013904223;

    return seed;
}

/// Random value in 0..(max-1)
pub fn rndint(max: u32) u32 {
    return rnd() % max;
}

/// Random value in min..max (inclusive)
pub fn rndrange(min: i32, max: i32) i32 {
    return min + @as(i32, @intCast(rnd() % @as(u32, @intCast(max - min + 1))));
}

// ---- Text helpers ----
/// Print an unsigned integer at x,y without pulling in fmt/format code.
pub fn num(value: u32, x: i32, y: i32, color: i32) void {
    var buf: [12:0]u8 = undefined;
    var i: usize = 11;

    buf[i] = 0;
    i -= 1;

    var v = value;

    if (v == 0) {
        buf[i] = '0';
        i -= 1;
    }

    while (v > 0) : (v /= 10) {
        buf[i] = @intCast(@as(u32, '0') + (v % 10));
        i -= 1;
    }

    text(@ptrCast(&buf[i + 1]), x, y, color);
}

/// Print a signed integer at x,y.
pub fn numi(value: i32, x: i32, y: i32, color: i32) void {
    if (value < 0) {
        text("-", x, y, color);
        num(@intCast(-value), x + 8, y, color);
    } else {
        num(@intCast(value), x, y, color);
    }
}

// ---- Miscellaneous ----
pub inline fn clamp(v: i32, lo: i32, hi: i32) i32 {
    return if (v < lo) lo else if (v > hi) hi else v;
}
