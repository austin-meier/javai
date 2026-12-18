const std = @import("std");
const bytecode = @import("bytecode.zig");
const codec = @import("../syntax/codec.zig");
const library = @import("../library.zig");
const lower = @import("lower.zig");

const Allocator = std.mem.Allocator;

const Shared = struct {
    pub const shared_nodes = true;

    pub fn handles(comptime _: type) bool {
        return false;
    }
};

pub const Body = struct {
    code: []const bytecode.Instr,
    constants: []const u64,
    handlers: []const bytecode.Handler,
    register_count: u16,
    marks: []const bytecode.Mark,
};

pub fn encode(arena: Allocator, image: lower.Image) codec.EncodeError![]u8 {
    const classes = try arena.dupe(bytecode.Class, image.classes);
    for (classes) |*class| class.source_text = "";
    const functions = try arena.dupe(bytecode.Function, image.functions);
    var bodies: std.ArrayList([]const u8) = .empty;
    for (functions) |*function| {
        if (function.code.len == 0) continue;
        function.body = @intCast(bodies.items.len);
        try bodies.append(arena, try encodeValue(arena, Body, .{
            .code = function.code,
            .constants = function.constants,
            .handlers = function.handlers,
            .register_count = function.register_count,
            .marks = function.marks,
        }));
        function.code = &.{};
        function.constants = &.{};
        function.handlers = &.{};
        function.marks = &.{};
    }
    var head = image;
    head.classes = classes;
    head.functions = functions;
    const head_bytes = try encodeValue(arena, lower.Image, head);
    var bytes: std.ArrayList(u8) = .empty;
    try appendWord(arena, &bytes, @intCast(head_bytes.len));
    try bytes.appendSlice(arena, head_bytes);
    try appendWord(arena, &bytes, @intCast(bodies.items.len));
    var offset: u32 = 0;
    for (bodies.items) |body| {
        try appendWord(arena, &bytes, offset);
        offset += @intCast(body.len);
    }
    try appendWord(arena, &bytes, offset);
    for (bodies.items) |body| try bytes.appendSlice(arena, body);
    return bytes.items;
}

fn encodeValue(arena: Allocator, comptime T: type, value: T) codec.EncodeError![]u8 {
    var encoder: codec.Encoder(Shared) = .{ .gpa = arena, .source = "", .hooks = .{} };
    try encoder.value(T, value);
    return encoder.bytes.items;
}

fn appendWord(arena: Allocator, bytes: *std.ArrayList(u8), value: u32) Allocator.Error!void {
    try bytes.appendSlice(arena, &std.mem.toBytes(std.mem.nativeToLittle(u32, value)));
}

fn word(bytes: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, bytes[at..][0..4], .little);
}

fn decodeValue(arena: Allocator, comptime T: type, bytes: []const u8) Allocator.Error!T {
    var decoder: codec.Decoder(Shared) = .{ .arena = arena, .source = "", .bytes = bytes, .hooks = .{} };
    var value: T = undefined;
    try decoder.into(T, &value);
    std.debug.assert(decoder.at == bytes.len);
    return value;
}

pub fn decode(arena: Allocator, bytes: []const u8) Allocator.Error!lower.Image {
    const head_len = word(bytes, 0);
    var image = try decodeValue(arena, lower.Image, bytes[4..][0..head_len]);
    for (@constCast(image.classes)) |*class| if (class.source_path) |path| {
        class.source_text = library.sourceOf(path);
    };
    image.bodies = bytes[4 + head_len ..];
    return image;
}

pub fn decodeBody(arena: Allocator, bodies: []const u8, index: u32) Allocator.Error!Body {
    const count = word(bodies, 0);
    const start = 4 + (count + 1) * 4;
    return decodeValue(arena, Body, bodies[start + word(bodies, 4 + index * 4) .. start + word(bodies, 4 + (index + 1) * 4)]);
}
