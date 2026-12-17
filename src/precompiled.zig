const std = @import("std");
const ast = @import("syntax/ast.zig");
const codec = @import("syntax/codec.zig");
const library = @import("library.zig");

const blob = @embedFile("library.ast");
const header_size = (library.classes.len + 1) * 4;

pub fn unit(arena: std.mem.Allocator, position: usize) std.mem.Allocator.Error!ast.CompilationUnit {
    const start = offset(position);
    return codec.decode(arena, library.classes[position].source, blob[header_size + start .. header_size + offset(position + 1)]);
}

fn offset(position: usize) u32 {
    return std.mem.readInt(u32, blob[position * 4 ..][0..4], .little);
}

test "every library class decodes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    for (0..library.classes.len) |position| _ = try unit(arena_state.allocator(), position);
}
