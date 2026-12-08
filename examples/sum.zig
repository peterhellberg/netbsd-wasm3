const std = @import("std");

pub fn main(init: std.process.Init.Minimal) !void {
    var args = try init.args.iterateAllocator(std.heap.wasm_allocator);
    defer args.deinit();
    _ = args.next(); // program name

    var sum: i64 = 0;
    while (args.next()) |arg| {
        sum += try std.fmt.parseInt(i64, arg, 10);
    }
    std.debug.print("sum = {d}\n", .{sum});
}
