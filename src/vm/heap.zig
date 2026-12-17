const std = @import("std");

const Allocator = std.mem.Allocator;

pub const Ref = u32;
pub const null_ref: Ref = 0;
pub const free_class: u32 = std.math.maxInt(u32);
pub const mark_bit: u32 = 1 << 31;

pub const Header = extern struct {
    class: u32,
    hash: u32,
};

const word = 8;
const max_words = std.math.maxInt(u32);
const length_offset = @sizeOf(Header);
const elements_offset = @sizeOf(Header) + 8;
const small_classes = 32;
const initial_threshold = 1 << 19;

pub const Heap = struct {
    gpa: Allocator,
    words: []u64,
    starts: []u64,
    top: u32,
    small_free: [small_classes + 1]Ref = @splat(0),
    large_free: Ref = 0,
    allocated_since_collection: usize = 0,
    threshold: usize = initial_threshold,

    pub fn init(gpa: Allocator, initial_words: usize) Allocator.Error!Heap {
        const words = try gpa.alloc(u64, @max(initial_words, 64));
        @memset(words, 0);
        const starts = try gpa.alloc(u64, bitmapWords(words.len));
        @memset(starts, 0);
        return .{ .gpa = gpa, .words = words, .starts = starts, .top = 1 };
    }

    pub fn deinit(heap: *Heap) void {
        heap.gpa.free(heap.words);
        heap.gpa.free(heap.starts);
    }

    fn bitmapWords(count: usize) usize {
        return std.math.divCeil(usize, count, 64) catch unreachable;
    }

    pub fn wantsCollection(heap: *const Heap) bool {
        return heap.allocated_since_collection >= heap.threshold;
    }

    pub fn isStart(heap: *const Heap, ref: Ref) bool {
        if (ref == 0 or ref >= heap.top) return false;
        return heap.starts[ref / 64] & (@as(u64, 1) << @intCast(ref % 64)) != 0;
    }

    pub fn setStart(heap: *Heap, ref: Ref, on: bool) void {
        const bit = @as(u64, 1) << @intCast(ref % 64);
        if (on) heap.starts[ref / 64] |= bit else heap.starts[ref / 64] &= ~bit;
    }

    pub fn allocate(heap: *Heap, class: u32, payload_bytes: usize) Allocator.Error!Ref {
        const total_words: u32 = @intCast(std.math.divCeil(usize, @sizeOf(Header) + payload_bytes, word) catch unreachable);
        const ref = heap.takeFree(total_words) orelse try heap.bump(total_words);
        @memset(heap.words[ref..][0..total_words], 0);
        heap.header(ref).* = .{ .class = class, .hash = 0 };
        heap.setStart(ref, true);
        heap.allocated_since_collection += total_words;
        return ref;
    }

    fn bump(heap: *Heap, total_words: u32) Allocator.Error!Ref {
        const needed = @as(usize, heap.top) + total_words;
        if (needed > max_words) return error.OutOfMemory;
        if (needed > heap.words.len) try heap.grow(needed);
        const ref = heap.top;
        heap.top = @intCast(needed);
        return ref;
    }

    fn grow(heap: *Heap, needed: usize) Allocator.Error!void {
        var capacity = heap.words.len;
        while (capacity < needed) capacity *|= 2;
        const old_len = heap.words.len;
        heap.words = try heap.gpa.realloc(heap.words, @min(capacity, max_words));
        @memset(heap.words[old_len..], 0);
        const old_bitmap = heap.starts.len;
        heap.starts = try heap.gpa.realloc(heap.starts, bitmapWords(heap.words.len));
        @memset(heap.starts[old_bitmap..], 0);
    }

    fn takeFree(heap: *Heap, total_words: u32) ?Ref {
        if (total_words <= small_classes and heap.small_free[total_words] != 0) {
            const ref = heap.small_free[total_words];
            heap.small_free[total_words] = @intCast(heap.words[ref + 1]);
            return ref;
        }
        var previous: Ref = 0;
        var current = heap.large_free;
        while (current != 0) {
            const size = heap.header(current).hash;
            const next: Ref = @intCast(heap.words[current + 1]);
            if (size >= total_words) {
                if (previous == 0) heap.large_free = next else heap.words[previous + 1] = next;
                const remainder = size - total_words;
                if (remainder > 0) heap.makeFree(current + total_words, remainder);
                return current;
            }
            previous = current;
            current = next;
        }
        return null;
    }

    pub fn makeFree(heap: *Heap, ref: Ref, size: u32) void {
        heap.header(ref).* = .{ .class = free_class, .hash = size };
        heap.setStart(ref, false);
        if (size < 2) return;
        if (size <= small_classes) {
            heap.words[ref + 1] = heap.small_free[size];
            heap.small_free[size] = ref;
        } else {
            heap.words[ref + 1] = heap.large_free;
            heap.large_free = ref;
        }
    }

    pub fn resetFreeLists(heap: *Heap) void {
        heap.small_free = @splat(0);
        heap.large_free = 0;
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

    pub fn allocateArray(heap: *Heap, class: u32, length: u32, element_size: u32) Allocator.Error!Ref {
        const ref = try heap.allocate(class, 8 + @as(usize, length) * element_size);
        std.mem.writeInt(u32, heap.bytes(ref)[length_offset..][0..4], length, .little);
        return ref;
    }

    pub fn arrayLength(heap: *const Heap, ref: Ref) u32 {
        return std.mem.readInt(u32, heap.bytes(ref)[length_offset..][0..4], .little);
    }

    pub fn arrayElements(heap: *const Heap, ref: Ref) [*]u8 {
        return heap.bytes(ref) + elements_offset;
    }

    pub fn newString(heap: *Heap, string_class: u32, units: []const u16) Allocator.Error!Ref {
        const ref = try heap.allocateArray(string_class, @intCast(units.len), 2);
        @memcpy(heap.stringUnits(ref), units);
        return ref;
    }

    pub fn newStringFromAscii(heap: *Heap, string_class: u32, text: []const u8) Allocator.Error!Ref {
        const ref = try heap.allocateArray(string_class, @intCast(text.len), 2);
        for (text, heap.stringUnits(ref)) |byte, *unit| unit.* = byte;
        return ref;
    }

    pub fn concatStrings(heap: *Heap, string_class: u32, left: Ref, right: Ref) Allocator.Error!Ref {
        const left_length = heap.stringLength(left);
        const right_length = heap.stringLength(right);
        const ref = try heap.allocateArray(string_class, @intCast(left_length + right_length), 2);
        const units = heap.stringUnits(ref);
        @memcpy(units[0..left_length], heap.stringUnits(left));
        @memcpy(units[left_length..], heap.stringUnits(right));
        return ref;
    }

    pub fn stringLength(heap: *const Heap, ref: Ref) usize {
        return heap.arrayLength(ref);
    }

    pub fn stringUnits(heap: *const Heap, ref: Ref) []u16 {
        const units: [*]u16 = @ptrCast(@alignCast(heap.arrayElements(ref)));
        return units[0..heap.stringLength(ref)];
    }
};

test "references are word offsets and survive heap growth" {
    var heap = try Heap.init(std.testing.allocator, 16);
    defer heap.deinit();
    const first = try heap.newStringFromAscii(1, "hello");
    try std.testing.expectEqual(@as(Ref, 1), first);
    var last: Ref = first;
    for (0..100) |_| last = try heap.newStringFromAscii(1, "padding padding");
    try std.testing.expect(heap.words.len > 64);
    try std.testing.expectEqual(@as(usize, 5), heap.stringLength(first));
    try std.testing.expectEqual(@as(u16, 'h'), heap.stringUnits(first)[0]);
    try std.testing.expectEqual(@as(u32, 1), heap.classOf(last));
    try std.testing.expect(heap.isStart(first) and heap.isStart(last) and !heap.isStart(first + 1));
    const joined = try heap.concatStrings(1, first, first);
    try std.testing.expectEqual(@as(usize, 10), heap.stringLength(joined));
}

test "freed blocks are reused by later allocations" {
    var heap = try Heap.init(std.testing.allocator, 64);
    defer heap.deinit();
    const small = try heap.allocate(7, 24);
    const big = try heap.allocate(7, 400);
    const top = heap.top;
    heap.makeFree(small, 4);
    heap.makeFree(big, 51);
    try std.testing.expectEqual(small, try heap.allocate(8, 24));
    try std.testing.expectEqual(big, try heap.allocate(8, 100));
    try std.testing.expect(heap.isStart(big));
    try std.testing.expectEqual(@as(u32, free_class), heap.classOf(big + 14));
    try std.testing.expectEqual(top, heap.top);
}
