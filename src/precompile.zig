const std = @import("std");
const library = @import("library.zig");
const parser = @import("syntax/parser.zig");
const codec = @import("syntax/codec.zig");
const location = @import("syntax/location.zig");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    var bytes: std.ArrayList(u8) = .empty;
    var offsets: [library.classes.len + 1]u32 = undefined;
    for (library.classes, offsets[0..library.classes.len]) |class, *offset| {
        offset.* = @intCast(bytes.items.len);
        const parsed = try parser.parse(arena, class.source);
        if (parsed.diagnostics.len > 0) {
            const at = location.locate(class.source, parsed.diagnostics[0].span.start);
            std.debug.print("{s}:{d}:{d}: error: {s}\n", .{ class.path, at.line, at.column, parsed.diagnostics[0].message });
            std.process.exit(1);
        }
        try bytes.appendSlice(arena, try codec.encode(arena, class.source, parsed.unit));
    }
    offsets[library.classes.len] = @intCast(bytes.items.len);
    var header: std.ArrayList(u8) = .empty;
    for (offsets) |offset| try header.appendSlice(arena, &std.mem.toBytes(std.mem.nativeToLittle(u32, offset)));
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[1], .data = try std.mem.concat(arena, u8, &.{ header.items, bytes.items }) });
}
