const std = @import("std");

const Allocator = std.mem.Allocator;

pub const Ref = u32;
pub const null_ref: Ref = 0;

pub const Header = extern struct {
    class: u32,
    hash: u32,
};

const word = 8;
const max_words = std.math.maxInt(u32);
const string_length_offset = @sizeOf(Header);
const string_units_offset = @sizeOf(Header) + 8;

pub const Heap = struct {
    gpa: Allocator,
    words: []u64,
    top: u32,

    pub fn init(gpa: Allocator, initial_words: usize) Allocator.Error!Heap {
        const words = try gpa.alloc(u64, @max(initial_words, 16));
        @memset(words, 0);
        return .{ .gpa = gpa, .words = words, .top = 1 };
    }

    pub fn deinit(heap: *Heap) void {
        heap.gpa.free(heap.words);
    }

    pub fn allocate(heap: *Heap, class: u32, payload_bytes: usize) Allocator.Error!Ref {
        const total_words = std.math.divCeil(usize, @sizeOf(Header) + payload_bytes, word) catch unreachable;
        const needed = @as(usize, heap.top) + total_words;
        if (needed > max_words) return error.OutOfMemory;
        if (needed > heap.words.len) try heap.grow(needed);
        const ref = heap.top;
        heap.top = @intCast(needed);
        @memset(heap.words[ref..needed], 0);
        heap.header(ref).* = .{ .class = class, .hash = 0 };
        return ref;
    }

    fn grow(heap: *Heap, needed: usize) Allocator.Error!void {
        var capacity = heap.words.len;
        while (capacity < needed) capacity *|= 2;
        const old_len = heap.words.len;
        heap.words = try heap.gpa.realloc(heap.words, @min(capacity, max_words));
        @memset(heap.words[old_len..], 0);
    }

    pub fn bytes(heap: *const Heap, ref: Ref) [*]u8 {
        return @ptrCast(&heap.words[ref]);
    }

    pub fn header(heap: *const Heap, ref: Ref) *Header {
        return @ptrCast(@alignCast(heap.bytes(ref)));
    }

    pub fn classOf(heap: *const Heap, ref: Ref) u32 {
        return heap.header(ref).class;
    }

    pub fn newString(heap: *Heap, string_class: u32, units: []const u16) Allocator.Error!Ref {
        const ref = try heap.allocate(string_class, 8 + units.len * 2);
        const base = heap.bytes(ref);
        std.mem.writeInt(u32, base[string_length_offset..][0..4], @intCast(units.len), .little);
        @memcpy(heap.stringUnits(ref), units);
        return ref;
    }

    pub fn newStringFromAscii(heap: *Heap, string_class: u32, text: []const u8) Allocator.Error!Ref {
        const ref = try heap.allocate(string_class, 8 + text.len * 2);
        const base = heap.bytes(ref);
        std.mem.writeInt(u32, base[string_length_offset..][0..4], @intCast(text.len), .little);
        for (text, heap.stringUnits(ref)) |byte, *unit| unit.* = byte;
        return ref;
    }

    pub fn concatStrings(heap: *Heap, string_class: u32, left: Ref, right: Ref) Allocator.Error!Ref {
        const left_length = heap.stringLength(left);
        const right_length = heap.stringLength(right);
        const ref = try heap.allocate(string_class, 8 + (left_length + right_length) * 2);
        const base = heap.bytes(ref);
        std.mem.writeInt(u32, base[string_length_offset..][0..4], @intCast(left_length + right_length), .little);
        const units = heap.stringUnits(ref);
        @memcpy(units[0..left_length], heap.stringUnits(left));
        @memcpy(units[left_length..], heap.stringUnits(right));
        return ref;
    }

    pub fn stringLength(heap: *const Heap, ref: Ref) usize {
        return std.mem.readInt(u32, heap.bytes(ref)[string_length_offset..][0..4], .little);
    }

    pub fn stringUnits(heap: *const Heap, ref: Ref) []u16 {
        const length = heap.stringLength(ref);
        const units: [*]u16 = @ptrCast(@alignCast(heap.bytes(ref) + string_units_offset));
        return units[0..length];
    }
};

test "references are word offsets and survive heap growth" {
    var heap = try Heap.init(std.testing.allocator, 16);
    defer heap.deinit();
    const first = try heap.newStringFromAscii(1, "hello");
    try std.testing.expectEqual(@as(Ref, 1), first);
    var last: Ref = first;
    for (0..100) |_| last = try heap.newStringFromAscii(1, "padding padding");
    try std.testing.expect(heap.words.len > 16);
    try std.testing.expectEqual(@as(usize, 5), heap.stringLength(first));
    try std.testing.expectEqual(@as(u16, 'h'), heap.stringUnits(first)[0]);
    try std.testing.expectEqual(@as(u32, 1), heap.classOf(last));
    const joined = try heap.concatStrings(1, first, first);
    try std.testing.expectEqual(@as(usize, 10), heap.stringLength(joined));
}
