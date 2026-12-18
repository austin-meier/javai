const std = @import("std");
const ast = @import("syntax/ast.zig");
const codec = @import("syntax/codec.zig");
const library = @import("library.zig");
const signature_format = @import("check/signatures.zig");
const types = @import("check/types.zig");

const Allocator = std.mem.Allocator;

const tree_blob = @embedFile("library.ast");
const signature_blob = @embedFile("library.sig");
const image_blob = @embedFile("library.img");
const reach_blob = @embedFile("library.reach");
const header_size = (library.classes.len + 1) * 4;
const signature_table: signature_format.Packed(library.classes.len) = .{ .bytes = signature_blob };

pub const trees = tree_blob.len > 0;
pub const signatures = signature_blob.len > 0;
pub const image = image_blob.len > 0;

pub fn libraryImage(arena: Allocator) Allocator.Error!@import("vm/lower.zig").Image {
    return @import("vm/image.zig").decode(arena, image_blob);
}

pub fn unit(arena: Allocator, position: usize) Allocator.Error!ast.CompilationUnit {
    return codec.decode(arena, library.classes[position].source, tree_blob[header_size + offset(position) .. header_size + offset(position + 1)]);
}

fn offset(position: usize) u32 {
    return std.mem.readInt(u32, tree_blob[position * 4 ..][0..4], .little);
}

pub fn reaches(arena: Allocator, index: usize) Allocator.Error![]const signature_format.Reach {
    return signature_format.reachesAt(arena, reach_blob, index);
}

pub fn signatureHeader() signature_format.Header {
    return signature_table.header();
}

pub fn signatureUnit(arena: Allocator, slots: []?*types.TypeVar, position: usize) Allocator.Error!signature_format.Unit {
    return signature_format.decodeUnit(arena, slots, signature_table.unit(position));
}

test "every library class decodes" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    for (0..library.classes.len) |position| _ = try unit(arena_state.allocator(), position);
}
