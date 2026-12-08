const std = @import("std");

export fn fib(n: u32) u32 {
    if (n < 2) return n;
    return fib(n - 1) + fib(n - 2);
}

pub fn main() void {
    std.debug.print("fib(10) = {d}\n", .{fib(10)});
}
