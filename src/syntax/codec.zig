const std = @import("std");
const ast = @import("ast.zig");

const Allocator = std.mem.Allocator;

pub const EncodeError = error{ OutOfMemory, SharedNode };

const Tree = struct {
    pub const shared_nodes = false;

    pub fn handles(comptime _: type) bool {
        return false;
    }
};

pub fn encode(gpa: Allocator, source: []const u8, unit: ast.CompilationUnit) EncodeError![]u8 {
    var encoder: Encoder(Tree) = .{ .gpa = gpa, .source = source, .hooks = .{} };
    defer encoder.seen.deinit(gpa);
    errdefer encoder.bytes.deinit(gpa);
    try encoder.value(ast.CompilationUnit, unit);
    return encoder.bytes.toOwnedSlice(gpa);
}

pub fn decode(arena: Allocator, source: []const u8, bytes: []const u8) Allocator.Error!ast.CompilationUnit {
    var decoder: Decoder(Tree) = .{ .arena = arena, .source = source, .bytes = bytes, .hooks = .{} };
    var unit: ast.CompilationUnit = undefined;
    try decoder.into(ast.CompilationUnit, &unit);
    std.debug.assert(decoder.at == bytes.len);
    return unit;
}

pub fn Encoder(comptime Hooks: type) type {
    return struct {
        const Self = @This();

        gpa: Allocator,
        source: []const u8,
        hooks: Hooks,
        bytes: std.ArrayList(u8) = .empty,
        seen: std.AutoHashMapUnmanaged(usize, void) = .empty,

        pub fn number(e: *Self, given: u64) Allocator.Error!void {
            var rest = given;
            while (rest >= 0x80) : (rest >>= 7) try e.bytes.append(e.gpa, @as(u8, @truncate(rest)) | 0x80);
            try e.bytes.append(e.gpa, @intCast(rest));
        }

        fn text(e: *Self, given: []const u8) Allocator.Error!void {
            const start = @intFromPtr(e.source.ptr);
            const at = @intFromPtr(given.ptr);
            if (given.len > 0 and at >= start and at + given.len <= start + e.source.len) {
                try e.number(at - start + 1);
                return e.number(given.len);
            }
            try e.number(0);
            try e.number(given.len);
            try e.bytes.appendSlice(e.gpa, given);
        }

        pub fn value(e: *Self, comptime T: type, given: T) EncodeError!void {
            if (comptime Hooks.handles(T)) return e.hooks.encode(e, T, given);
            if (T == []const u8) return e.text(given);
            switch (@typeInfo(T)) {
                .void => {},
                .bool => try e.bytes.append(e.gpa, @intFromBool(given)),
                .int => |int| {
                    if (int.signedness == .signed) @compileError("no signed integers in the syntax tree");
                    try e.number(given);
                },
                .@"enum" => try e.number(@backingInt(given)),
                .optional => |optional| if (given) |present| {
                    try e.bytes.append(e.gpa, 1);
                    try e.value(optional.child, present);
                } else try e.bytes.append(e.gpa, 0),
                .pointer => |pointer| switch (pointer.size) {
                    .one => {
                        if (!Hooks.shared_nodes) {
                            const fresh = try e.seen.getOrPut(e.gpa, @intFromPtr(given));
                            if (fresh.found_existing) return error.SharedNode;
                        }
                        try e.value(pointer.child, given.*);
                    },
                    .slice => {
                        try e.number(given.len);
                        for (given) |item| try e.value(pointer.child, item);
                    },
                    else => @compileError("unsupported pointer in the syntax tree: " ++ @typeName(T)),
                },
                .@"struct" => |structure| if (structure.layout == .@"packed") {
                    try e.number(@as(structure.backing_integer.?, @bitCast(given)));
                } else inline for (structure.field_names, structure.field_types) |name, Field| try e.value(Field, @field(given, name)),
                .@"union" => |choice| {
                    const Tag = choice.tag_type orelse @compileError("untagged union in the syntax tree: " ++ @typeName(T));
                    try e.number(@backingInt(@as(Tag, given)));
                    switch (given) {
                        inline else => |payload| try e.value(@TypeOf(payload), payload),
                    }
                },
                else => @compileError("unsupported type in the syntax tree: " ++ @typeName(T)),
            }
        }
    };
}

pub fn Decoder(comptime Hooks: type) type {
    return struct {
        const Self = @This();

        arena: Allocator,
        source: []const u8,
        bytes: []const u8,
        hooks: Hooks,
        at: usize = 0,

        pub fn number(d: *Self) u64 {
            var result: u64 = 0;
            var shift: u6 = 0;
            while (true) : (shift += 7) {
                const byte = d.bytes[d.at];
                d.at += 1;
                result |= @as(u64, byte & 0x7f) << shift;
                if (byte < 0x80) return result;
            }
        }

        fn text(d: *Self) []const u8 {
            const place = d.number();
            const len: usize = @intCast(d.number());
            if (place > 0) {
                const start: usize = @intCast(place - 1);
                return d.source[start..][0..len];
            }
            defer d.at += len;
            return d.bytes[d.at..][0..len];
        }

        pub fn into(d: *Self, comptime T: type, slot: *T) Allocator.Error!void {
            if (comptime Hooks.handles(T)) return d.hooks.decode(d, T, slot);
            if (T == []const u8) {
                slot.* = d.text();
                return;
            }
            switch (@typeInfo(T)) {
                .void => {},
                .bool => {
                    slot.* = d.bytes[d.at] != 0;
                    d.at += 1;
                },
                .int => slot.* = @intCast(d.number()),
                .@"enum" => slot.* = @fromBackingInt(@intCast(d.number())),
                .optional => |optional| {
                    const present = d.bytes[d.at] != 0;
                    d.at += 1;
                    if (present) {
                        slot.* = @as(optional.child, undefined);
                        try d.into(optional.child, &slot.*.?);
                    } else slot.* = null;
                },
                .pointer => |pointer| switch (pointer.size) {
                    .one => {
                        const node = try d.arena.create(pointer.child);
                        try d.into(pointer.child, node);
                        slot.* = node;
                    },
                    .slice => {
                        const len: usize = @intCast(d.number());
                        const items = try d.arena.alloc(pointer.child, len);
                        for (items) |*item| try d.into(pointer.child, item);
                        slot.* = items;
                    },
                    else => comptime unreachable,
                },
                .@"struct" => |structure| if (structure.layout == .@"packed") {
                    slot.* = @bitCast(@as(structure.backing_integer.?, @intCast(d.number())));
                } else inline for (structure.field_names, structure.field_types) |name, Field| try d.into(Field, &@field(slot, name)),
                .@"union" => |choice| {
                    const tag: choice.tag_type.? = @fromBackingInt(@intCast(d.number()));
                    switch (tag) {
                        inline else => |known| {
                            slot.* = @unionInit(T, @tagName(known), undefined);
                            try d.into(@FieldType(T, @tagName(known)), &@field(slot.*, @tagName(known)));
                        },
                    }
                },
                else => comptime unreachable,
            }
        }
    };
}

test "a decoded tree prints the same as the parsed one" {
    const parser = @import("parser.zig");
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source =
        \\package demo;
        \\import java.util.*;
        \\@SuppressWarnings({"a", "b"})
        \\public final class Demo<T extends Comparable<? super T>> implements Runnable {
        \\    private static final int[] SIZES = {1, 2, 3};
        \\    enum Color { RED { int x() { return 1; } }, GREEN }
        \\    record Pair<A, B>(A first, B second) {}
        \\    public void run() {
        \\        var list = new ArrayList<String>();
        \\        for (int i = 0; i < SIZES.length; i++) list.add("n" + i);
        \\        list.forEach(s -> System.out.println(s));
        \\        Object o = list;
        \\        if (o instanceof List<?> l && !l.isEmpty()) {}
        \\        String text = switch (list.size()) { case 0 -> "none"; default -> { yield "some"; } };
        \\        try (var r = (AutoCloseable) () -> {}) {} catch (Exception | Error e) {} finally {}
        \\        label: while (true) break label;
        \\        Runnable m = this::run;
        \\        char c = '\n';
        \\    }
        \\}
    ;
    const parsed = try parser.parse(arena, source);
    try std.testing.expectEqual(0, parsed.diagnostics.len);
    const bytes = try encode(std.testing.allocator, source, parsed.unit);
    defer std.testing.allocator.free(bytes);
    const decoded = try decode(arena, source, bytes);
    try std.testing.expectEqualStrings(try printed(arena, parsed.unit), try printed(arena, decoded));
}

fn printed(arena: Allocator, unit: ast.CompilationUnit) ![]const u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    try @import("sexpr.zig").writeUnit(&out.writer, unit);
    return out.written();
}
