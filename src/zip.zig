const std = @import("std");

const Allocator = std.mem.Allocator;

pub const Error = error{ InvalidZip, UnsupportedZip, OutOfMemory };

const end_signature = "PK\x05\x06";
const entry_signature = "PK\x01\x02";
const local_signature = "PK\x03\x04";
const end_size = 22;
const entry_size = 46;
const local_size = 30;
const max_comment = 65535;

pub const Entry = struct {
    name: []const u8,
    method: u16,
    checksum: u32,
    size: u32,
    packed_bytes: []const u8,

    pub fn read(entry: Entry, arena: Allocator) Error![]const u8 {
        const content = switch (entry.method) {
            0 => entry.packed_bytes,
            8 => try inflate(arena, entry.packed_bytes, entry.size),
            else => return error.UnsupportedZip,
        };
        if (content.len != entry.size or std.hash.Crc32.hash(content) != entry.checksum) return error.InvalidZip;
        return content;
    }
};

fn inflate(arena: Allocator, bytes: []const u8, size: u32) Error![]const u8 {
    var input: std.Io.Reader = .fixed(bytes);
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var decompress: std.compress.flate.Decompress = .init(&input, .raw, &window);
    const content = try arena.alloc(u8, size);
    decompress.reader.readSliceAll(content) catch return error.InvalidZip;
    return content;
}

pub const Iterator = struct {
    bytes: []const u8,
    at: usize,
    left: u16,

    pub fn init(bytes: []const u8) Error!Iterator {
        if (bytes.len < end_size) return error.InvalidZip;
        const earliest = bytes.len -| (end_size + max_comment);
        var at = bytes.len - end_size;
        while (!std.mem.eql(u8, bytes[at..][0..4], end_signature)) {
            if (at == earliest) return error.InvalidZip;
            at -= 1;
        }
        const count = number(u16, bytes[at + 10 ..]);
        const start = number(u32, bytes[at + 16 ..]);
        if (count == std.math.maxInt(u16) or start == std.math.maxInt(u32)) return error.UnsupportedZip;
        return .{ .bytes = bytes, .at = start, .left = count };
    }

    pub fn next(iterator: *Iterator) Error!?Entry {
        if (iterator.left == 0) return null;
        iterator.left -= 1;
        const header = try iterator.slice(iterator.at, entry_size);
        if (!std.mem.startsWith(u8, header, entry_signature)) return error.InvalidZip;
        const name_size = number(u16, header[28..]);
        const name = try iterator.slice(iterator.at + entry_size, name_size);
        const local_at = number(u32, header[42..]);
        const local = try iterator.slice(local_at, local_size);
        if (!std.mem.startsWith(u8, local, local_signature)) return error.InvalidZip;
        const data_at = @as(usize, local_at) + local_size + number(u16, local[26..]) + number(u16, local[28..]);
        iterator.at += entry_size + @as(usize, name_size) + number(u16, header[30..]) + number(u16, header[32..]);
        return .{
            .name = name,
            .method = number(u16, header[10..]),
            .checksum = number(u32, header[16..]),
            .size = number(u32, header[24..]),
            .packed_bytes = try iterator.slice(data_at, number(u32, header[20..])),
        };
    }

    fn slice(iterator: *const Iterator, at: usize, size: usize) Error![]const u8 {
        if (at > iterator.bytes.len or size > iterator.bytes.len - at) return error.InvalidZip;
        return iterator.bytes[at..][0..size];
    }
};

fn number(comptime T: type, bytes: []const u8) T {
    return std.mem.readInt(T, bytes[0..@sizeOf(T)], .little);
}

pub const Item = struct {
    name: []const u8,
    content: []const u8,
};

pub fn create(arena: Allocator, items: []const Item) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var directory: std.ArrayList(u8) = .empty;
    for (items) |item| {
        const at: u32 = @intCast(out.items.len);
        try out.appendSlice(arena, local_signature);
        try appendNumbers(arena, &out, u16, &.{ 10, 0, 0, 0, 0 });
        try appendDetails(arena, &out, item);
        try appendNumbers(arena, &out, u16, &.{0});
        try out.appendSlice(arena, item.name);
        try out.appendSlice(arena, item.content);
        try directory.appendSlice(arena, entry_signature);
        try appendNumbers(arena, &directory, u16, &.{ 10, 10, 0, 0, 0, 0 });
        try appendDetails(arena, &directory, item);
        try appendNumbers(arena, &directory, u16, &.{ 0, 0, 0, 0, 0, 0 });
        try appendNumbers(arena, &directory, u32, &.{at});
        try directory.appendSlice(arena, item.name);
    }
    const start: u32 = @intCast(out.items.len);
    const count: u16 = @intCast(items.len);
    try out.appendSlice(arena, directory.items);
    try out.appendSlice(arena, end_signature);
    try appendNumbers(arena, &out, u16, &.{ 0, 0, count, count });
    try appendNumbers(arena, &out, u32, &.{ @intCast(directory.items.len), start });
    try appendNumbers(arena, &out, u16, &.{0});
    return out.items;
}

fn appendDetails(arena: Allocator, out: *std.ArrayList(u8), item: Item) Allocator.Error!void {
    const size: u32 = @intCast(item.content.len);
    try appendNumbers(arena, out, u32, &.{ std.hash.Crc32.hash(item.content), size, size });
    try appendNumbers(arena, out, u16, &.{@intCast(item.name.len)});
}

fn appendNumbers(arena: Allocator, out: *std.ArrayList(u8), comptime T: type, numbers: []const T) Allocator.Error!void {
    for (numbers) |value| try out.appendSlice(arena, &std.mem.toBytes(std.mem.nativeToLittle(T, value)));
}

test "entries come back out, and damage is noticed" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const bytes = try arena.dupe(u8, try create(arena, &.{ .{ .name = "a/B.java", .content = "class B {}" }, .{ .name = "empty", .content = "" } }));
    var entries = try Iterator.init(bytes);
    const first = (try entries.next()).?;
    try std.testing.expectEqualStrings("a/B.java", first.name);
    try std.testing.expectEqualStrings("class B {}", try first.read(arena));
    try std.testing.expectEqualStrings("", try (try entries.next()).?.read(arena));
    try std.testing.expectEqual(null, try entries.next());
    bytes[local_size + "a/B.java".len] ^= 1;
    var damaged = try Iterator.init(bytes);
    try std.testing.expectError(error.InvalidZip, (try damaged.next()).?.read(arena));
    try std.testing.expectError(error.InvalidZip, Iterator.init("not a zip file, but long enough"));
    for (0..bytes.len) |cut| {
        var partial = Iterator.init(bytes[0..cut]) catch continue;
        while (partial.next() catch null) |entry| _ = entry.read(arena) catch {};
    }
}
