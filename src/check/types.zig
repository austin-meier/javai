const std = @import("std");

pub const ClassId = u32;
pub const object_id: ClassId = 0;
pub const string_id: ClassId = 1;

pub const ClassType = struct {
    id: ClassId,
    args: []const Type = &.{},
};

pub const TypeVar = struct {
    name: []const u8,
    bounds: []const Type = &.{},
    fixed: ?Type = null,
};

pub const Wildcard = struct {
    kind: Kind,
    bound: Type,

    pub const Kind = enum { unbounded, extends, super };
};

pub const Type = union(enum) {
    boolean,
    byte,
    short,
    char,
    int,
    long,
    float,
    double,
    void,
    null,
    class: ClassType,
    array: *const Type,
    type_var: *const TypeVar,
    wildcard: *const Wildcard,

    pub fn of(id: ClassId) Type {
        return .{ .class = .{ .id = id } };
    }

    pub fn classId(t: Type) ?ClassId {
        return if (t == .class) t.class.id else null;
    }

    pub fn isClass(t: Type, id: ClassId) bool {
        return t == .class and t.class.id == id;
    }

    pub fn eql(a: Type, b: Type) bool {
        return switch (a) {
            .class => |class| b == .class and b.class.id == class.id and eqlAll(class.args, b.class.args),
            .array => |element| b == .array and element.eql(b.array.*),
            .type_var => |variable| b == .type_var and b.type_var == variable,
            .wildcard => |wildcard| b == .wildcard and b.wildcard.kind == wildcard.kind and
                (wildcard.kind == .unbounded or wildcard.bound.eql(b.wildcard.bound)),
            else => std.meta.activeTag(a) == std.meta.activeTag(b),
        };
    }

    pub fn eqlAll(a: []const Type, b: []const Type) bool {
        if (a.len != b.len) return false;
        for (a, b) |left, right| if (!left.eql(right)) return false;
        return true;
    }

    pub fn isPrimitive(t: Type) bool {
        return switch (t) {
            .boolean, .byte, .short, .char, .int, .long, .float, .double => true,
            else => false,
        };
    }

    pub fn isNumeric(t: Type) bool {
        return t.isPrimitive() and t != .boolean;
    }

    pub fn isIntegral(t: Type) bool {
        return switch (t) {
            .byte, .short, .char, .int, .long => true,
            else => false,
        };
    }

    pub fn isReference(t: Type) bool {
        return switch (t) {
            .null, .class, .array, .type_var => true,
            else => false,
        };
    }

    pub fn widensTo(from: Type, to: Type) bool {
        return switch (from) {
            .byte => switch (to) {
                .short, .int, .long, .float, .double => true,
                else => false,
            },
            .short, .char => switch (to) {
                .int, .long, .float, .double => true,
                else => false,
            },
            .int => switch (to) {
                .long, .float, .double => true,
                else => false,
            },
            .long => to == .float or to == .double,
            .float => to == .double,
            else => false,
        };
    }

    pub fn unaryPromoted(t: Type) Type {
        return switch (t) {
            .byte, .short, .char => .int,
            else => t,
        };
    }

    pub fn binaryPromoted(a: Type, b: Type) Type {
        if (a == .double or b == .double) return .double;
        if (a == .float or b == .float) return .float;
        if (a == .long or b == .long) return .long;
        return .int;
    }
};

test "primitive widening follows the JLS table" {
    try std.testing.expect(Type.widensTo(.byte, .short));
    try std.testing.expect(Type.widensTo(.char, .int));
    try std.testing.expect(!Type.widensTo(.char, .short));
    try std.testing.expect(!Type.widensTo(.short, .char));
    try std.testing.expect(Type.widensTo(.long, .float));
    try std.testing.expect(!Type.widensTo(.double, .float));
    try std.testing.expect(!Type.widensTo(.boolean, .int));
}

test "binary numeric promotion" {
    try std.testing.expectEqual(Type.int, Type.binaryPromoted(.byte, .char));
    try std.testing.expectEqual(Type.long, Type.binaryPromoted(.int, .long));
    try std.testing.expectEqual(Type.float, Type.binaryPromoted(.long, .float));
    try std.testing.expectEqual(Type.double, Type.binaryPromoted(.float, .double));
}
