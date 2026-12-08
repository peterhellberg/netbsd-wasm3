const std = @import("std");

pub fn main() void {
    std.debug.print(
        "Hello from Zig on wasm3, under NetBSD on a Wii!\n",
        .{},
    );
}
