const std = @import("std");
const ast = @import("../syntax/ast.zig");
const codec = @import("../syntax/codec.zig");
const checker = @import("checker.zig");
const tir = @import("tir.zig");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const Type = types.Type;
const TypeVar = types.TypeVar;

pub const Reach = struct {
    kind: Kind,
    id: u32,

    pub const Kind = enum { method, overrides, class };
};

pub fn packReaches(gpa: Allocator, lists: []const []const Reach) codec.EncodeError![]u8 {
    const encoded = try gpa.alloc([]const u8, lists.len);
    for (lists, encoded) |list, *slot| {
        var encoder: codec.Encoder(NoHooks) = .{ .gpa = gpa, .source = "", .hooks = .{} };
        try encoder.value([]const Reach, list);
        slot.* = encoder.bytes.items;
    }
    var bytes: std.ArrayList(u8) = .empty;
    try appendWord(gpa, &bytes, @intCast(lists.len));
    var offset: u32 = 0;
    for (encoded) |list| {
        try appendWord(gpa, &bytes, offset);
        offset += @intCast(list.len);
    }
    try appendWord(gpa, &bytes, offset);
    for (encoded) |list| try bytes.appendSlice(gpa, list);
    return bytes.items;
}

pub fn reachesAt(arena: Allocator, bytes: []const u8, index: usize) Allocator.Error![]const Reach {
    const count = std.mem.readInt(u32, bytes[0..4], .little);
    const start = 4 + (count + 1) * 4;
    const from = std.mem.readInt(u32, bytes[4 + index * 4 ..][0..4], .little);
    const to = std.mem.readInt(u32, bytes[4 + (index + 1) * 4 ..][0..4], .little);
    var decoder: codec.Decoder(NoHooks) = .{ .arena = arena, .source = "", .bytes = bytes[start + from .. start + to], .hooks = .{} };
    var list: []const Reach = undefined;
    try decoder.into([]const Reach, &list);
    return list;
}

const NoHooks = struct {
    pub const shared_nodes = true;

    pub fn handles(comptime _: type) bool {
        return false;
    }
};

pub const Header = struct {
    classes: u32,
    methods: u32,
    fields: u32,
    vars: u32,
};

pub const Unit = struct {
    classes: []const Class,
    methods: []const Method,
    fields: []const Field,
    vars: []const Var,
    needs: []const u32,
};

pub const Class = struct {
    id: u32,
    special: checker.Special,
    name: []const u8,
    binary_name: []const u8,
    package: []const u8,
    kind: tir.ClassKind,
    abstract: bool,
    superclass: ?u32,
    enclosing: ?u32,
    implicit: bool,
    interfaces: []const u32,
    imports: []const checker.ImportedName,
    static_imports: []const checker.ImportedName,
    closure: ?Closure,
    outer_param_count: u32,
    superset: bool,
    trusted: bool,
    null_marked: bool,
    access: tir.Access,
    type_params: []const *const TypeVar,
    local: bool,
    super_type: ?Type,
    interface_types: []const Type,
    implementations: []const tir.Implementation,
    methods: []const u32,
    fields: []const u32,
};

pub const Closure = struct {
    outer: ?u32,
    field: ?u32,
};

pub const Link = union(enum) {
    none,
    method: u32,
    constructor: u32,
    default_constructor,
};

pub const Method = struct {
    id: u32,
    name: []const u8,
    owner: u32,
    kind: tir.MethodKind,
    abstract: bool,
    private: bool,
    params: []const Type,
    return_type: Type,
    native: bool,
    span: ast.Span,
    type_params: []const *const TypeVar,
    overrides: []const u32,
    return_nullness: tir.Nullness,
    param_nullness: []const tir.Nullness,
    variadic: bool,
    generated: bool,
    access: tir.Access,
    link: Link,
};

pub const Field = struct {
    id: u32,
    field: tir.Field,
    member: ?u32,
    declarator: u32,
    final: bool,
};

pub const Var = struct {
    id: u32,
    name: []const u8,
    bounds: []const Type,
    fixed: ?Type,
};

pub const VarIds = struct {
    pub const shared_nodes = true;
    ids: *const std.AutoHashMapUnmanaged(*const TypeVar, u32),

    pub fn handles(comptime T: type) bool {
        return T == *const TypeVar;
    }

    pub fn encode(hooks: VarIds, e: anytype, comptime _: type, variable: *const TypeVar) codec.EncodeError!void {
        try e.number(hooks.ids.get(variable).?);
    }
};

pub const VarSlots = struct {
    pub const shared_nodes = true;
    slots: []?*TypeVar,

    pub fn handles(comptime T: type) bool {
        return T == *const TypeVar;
    }

    pub fn decode(hooks: VarSlots, d: anytype, comptime _: type, slot: **const TypeVar) Allocator.Error!void {
        slot.* = try slotFor(d.arena, hooks.slots, @intCast(d.number()));
    }
};

fn slotFor(arena: Allocator, slots: []?*TypeVar, id: usize) Allocator.Error!*TypeVar {
    if (slots[id]) |known| return known;
    const fresh = try arena.create(TypeVar);
    fresh.* = .{ .name = "" };
    slots[id] = fresh;
    return fresh;
}

pub fn encodeUnit(gpa: Allocator, ids: *const std.AutoHashMapUnmanaged(*const TypeVar, u32), unit: Unit) codec.EncodeError![]u8 {
    var encoder: codec.Encoder(VarIds) = .{ .gpa = gpa, .source = "", .hooks = .{ .ids = ids } };
    defer encoder.seen.deinit(gpa);
    errdefer encoder.bytes.deinit(gpa);
    try encoder.value(Unit, unit);
    return encoder.bytes.toOwnedSlice(gpa);
}

pub fn decodeUnit(arena: Allocator, slots: []?*TypeVar, bytes: []const u8) Allocator.Error!Unit {
    var decoder: codec.Decoder(VarSlots) = .{ .arena = arena, .source = "", .bytes = bytes, .hooks = .{ .slots = slots } };
    var unit: Unit = undefined;
    try decoder.into(Unit, &unit);
    std.debug.assert(decoder.at == bytes.len);
    for (unit.vars) |variable| {
        (try slotFor(arena, slots, variable.id)).* = .{ .name = variable.name, .bounds = variable.bounds, .fixed = variable.fixed };
    }
    return unit;
}

pub fn pack(gpa: Allocator, header: Header, units: []const []const u8) Allocator.Error![]u8 {
    var bytes: std.ArrayList(u8) = .empty;
    errdefer bytes.deinit(gpa);
    for ([_]u32{ header.classes, header.methods, header.fields, header.vars }) |count| try appendWord(gpa, &bytes, count);
    var offset: u32 = 0;
    for (units) |unit| {
        try appendWord(gpa, &bytes, offset);
        offset += @intCast(unit.len);
    }
    try appendWord(gpa, &bytes, offset);
    for (units) |unit| try bytes.appendSlice(gpa, unit);
    return bytes.toOwnedSlice(gpa);
}

fn appendWord(gpa: Allocator, bytes: *std.ArrayList(u8), word: u32) Allocator.Error!void {
    try bytes.appendSlice(gpa, &std.mem.toBytes(std.mem.nativeToLittle(u32, word)));
}

pub fn Packed(comptime unit_count: usize) type {
    return struct {
        bytes: []const u8,

        const Self = @This();
        const data_start = (4 + unit_count + 1) * 4;

        fn word(table: Self, index: usize) u32 {
            return std.mem.readInt(u32, table.bytes[index * 4 ..][0..4], .little);
        }

        pub fn header(table: Self) Header {
            return .{ .classes = table.word(0), .methods = table.word(1), .fields = table.word(2), .vars = table.word(3) };
        }

        pub fn unit(table: Self, position: usize) []const u8 {
            return table.bytes[data_start + table.word(4 + position) .. data_start + table.word(4 + position + 1)];
        }
    };
}

pub fn walkType(t: Type, context: anytype) Allocator.Error!void {
    switch (t) {
        .class => |class| {
            try context.class(class.id);
            for (class.args) |arg| try walkType(arg, context);
        },
        .array => |element| try walkType(element.*, context),
        .type_var => |variable| if (try context.variable(variable)) {
            for (variable.bounds) |bound| try walkType(bound, context);
            if (variable.fixed) |fixed| try walkType(fixed, context);
        },
        .wildcard => |wildcard| try walkType(wildcard.bound, context),
        else => {},
    }
}
