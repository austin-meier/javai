const std = @import("std");

pub const Location = struct {
    line: u32,
    column: u32,
};

pub fn locate(source: []const u8, offset: u32) Location {
    const before = source[0..offset];
    const line_start = if (std.mem.lastIndexOfScalar(u8, before, '\n')) |newline| newline + 1 else 0;
    return .{
        .line = @intCast(std.mem.countScalar(u8, before, '\n') + 1),
        .column = @intCast(offset - line_start + 1),
    };
}

test "locate counts lines and columns from one" {
    const source = "class A {\n  int x;\n}";
    try std.testing.expectEqual(Location{ .line = 1, .column = 1 }, locate(source, 0));
    try std.testing.expectEqual(Location{ .line = 2, .column = 3 }, locate(source, 12));
    try std.testing.expectEqual(Location{ .line = 3, .column = 1 }, locate(source, 19));
}
