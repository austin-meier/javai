const std = @import("std");
const library = @import("library.zig");
const parser = @import("syntax/parser.zig");
const codec = @import("syntax/codec.zig");
const location = @import("syntax/location.zig");
const checker = @import("check/checker.zig");
const signatures = @import("check/signatures.zig");
const lower = @import("vm/lower.zig");
const image_format = @import("vm/image.zig");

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

    var library_checker: checker.Checker = .{ .arena = arena, .io = init.io };
    try library_checker.declareLibrary();
    failOnDiagnostics(&library_checker);
    const exported = try library_checker.exportSignatures();
    library_checker.records_reaches = true;
    try library_checker.checkLibraryBodies();
    failOnDiagnostics(&library_checker);
    const program: @import("check/tir.zig").Program = .{ .classes = try library_checker.snapshotClasses(), .methods = library_checker.methods.items, .fields = library_checker.fields.items };
    const image = try lower.lowerLibrary(arena, program, &exported.var_ids);
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[3], .data = try image_format.encode(arena, image) });
    const counts: signatures.Header = .{
        .classes = @intCast(image.classes.len),
        .methods = @intCast(image.functions.len),
        .fields = @intCast(library_checker.fields.items.len),
        .vars = exported.var_ids.count(),
    };
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[2], .data = try signatures.pack(arena, counts, exported.units) });
    const lists = try arena.alloc([]const signatures.Reach, counts.methods + counts.classes + counts.methods);
    for (lists[0 .. counts.methods + counts.classes], 0..) |*list, index| {
        const recorded = if (index < counts.methods) library_checker.method_reaches.get(@intCast(index)) else library_checker.class_reaches.get(@intCast(index - counts.methods));
        list.* = if (recorded) |known| known.items else &.{};
    }
    for (lists[counts.methods + counts.classes ..], 0..) |*list, method_id| {
        const method = library_checker.methods.items[method_id];
        if (method.kind != .instance or method.private) {
            list.* = &.{};
            continue;
        }
        const overriders = try library_checker.libraryOverriders(@intCast(method_id));
        const reaches = try arena.alloc(signatures.Reach, overriders.len);
        for (overriders, reaches) |overrider, *reach| reach.* = .{ .kind = .method, .id = overrider };
        list.* = reaches;
    }
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[4], .data = try signatures.packReaches(arena, lists) });
}

fn failOnDiagnostics(library_checker: *const checker.Checker) void {
    for (library_checker.diagnostics.items) |diagnostic| {
        const at = location.locate(library.sourceOf(diagnostic.path), diagnostic.span.start);
        std.debug.print("{s}:{d}:{d}: error: {s}\n", .{ diagnostic.path, at.line, at.column, diagnostic.message });
    }
    if (library_checker.diagnostics.items.len > 0) std.process.exit(1);
}
