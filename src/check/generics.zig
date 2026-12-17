const std = @import("std");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const Type = types.Type;
const TypeVar = types.TypeVar;
const Wildcard = types.Wildcard;

pub const Substitution = struct {
    vars: []const *const TypeVar,
    args: []const Type,

    pub const empty: Substitution = .{ .vars = &.{}, .args = &.{} };

    fn lookup(s: Substitution, variable: *const TypeVar) ?Type {
        for (s.vars, 0..) |candidate, index| {
            if (candidate == variable and index < s.args.len) return s.args[index];
        }
        return null;
    }
};

pub fn substitute(arena: Allocator, t: Type, s: Substitution) Allocator.Error!Type {
    if (s.vars.len == 0) return t;
    return switch (t) {
        .type_var => |variable| s.lookup(variable) orelse t,
        .class => |class| {
            if (class.args.len == 0) return t;
            const args = try arena.alloc(Type, class.args.len);
            for (class.args, args) |arg, *slot| slot.* = try substitute(arena, arg, s);
            return .{ .class = .{ .id = class.id, .args = args } };
        },
        .array => |element| {
            const replaced = try arena.create(Type);
            replaced.* = try substitute(arena, element.*, s);
            return .{ .array = replaced };
        },
        .wildcard => |wildcard| {
            if (wildcard.kind == .unbounded) return t;
            const bound = try substitute(arena, wildcard.bound, s);
            const flattened = if (bound == .wildcard) (if (bound.wildcard.kind == wildcard.kind) bound.wildcard.bound else return unboundedWildcard(arena)) else bound;
            const replaced = try arena.create(Wildcard);
            replaced.* = .{ .kind = wildcard.kind, .bound = flattened };
            return .{ .wildcard = replaced };
        },
        else => t,
    };
}

pub fn substituteAll(arena: Allocator, list: []const Type, s: Substitution) Allocator.Error![]const Type {
    if (s.vars.len == 0) return list;
    const result = try arena.alloc(Type, list.len);
    for (list, result) |t, *slot| slot.* = try substitute(arena, t, s);
    return result;
}

fn unboundedWildcard(arena: Allocator) Allocator.Error!Type {
    const wildcard = try arena.create(Wildcard);
    wildcard.* = .{ .kind = .unbounded, .bound = Type.of(types.object_id) };
    return .{ .wildcard = wildcard };
}

pub fn upperBound(t: Type) Type {
    if (t != .wildcard) return t;
    return switch (t.wildcard.kind) {
        .extends => t.wildcard.bound,
        .unbounded, .super => Type.of(types.object_id),
    };
}

pub fn lowerBound(t: Type) Type {
    if (t != .wildcard) return t;
    return switch (t.wildcard.kind) {
        .super => t.wildcard.bound,
        .unbounded, .extends => .null,
    };
}

pub fn mentions(t: Type, vars: []const *const TypeVar) bool {
    return switch (t) {
        .type_var => |variable| std.mem.indexOfScalar(*const TypeVar, vars, variable) != null,
        .class => |class| for (class.args) |arg| {
            if (mentions(arg, vars)) break true;
        } else false,
        .array => |element| mentions(element.*, vars),
        .wildcard => |wildcard| wildcard.kind != .unbounded and mentions(wildcard.bound, vars),
        else => false,
    };
}

pub fn varTypes(arena: Allocator, vars: []const *const TypeVar) Allocator.Error![]const Type {
    const result = try arena.alloc(Type, vars.len);
    for (vars, result) |variable, *slot| slot.* = .{ .type_var = variable };
    return result;
}

test "substitution replaces variables inside arguments, arrays and wildcards" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const t: TypeVar = .{ .name = "T" };
    const vars = [_]*const TypeVar{&t};
    const string = Type.of(types.string_id);
    const s: Substitution = .{ .vars = &vars, .args = &.{string} };
    const element: Type = .{ .type_var = &t };
    const wildcard: Wildcard = .{ .kind = .extends, .bound = element };
    const list: Type = .{ .class = .{ .id = 7, .args = &.{ element, .{ .wildcard = &wildcard } } } };
    const replaced = try substitute(arena, list, s);
    try std.testing.expect(replaced.class.args[0].eql(string));
    try std.testing.expect(replaced.class.args[1].wildcard.bound.eql(string));
    const array: Type = .{ .array = &element };
    try std.testing.expect((try substitute(arena, array, s)).array.eql(string));
    try std.testing.expect(mentions(list, &vars));
    try std.testing.expect(!mentions(replaced, &vars));
}

test "wildcard bounds give the readable and writable types" {
    const string = Type.of(types.string_id);
    const extends: Wildcard = .{ .kind = .extends, .bound = string };
    const super: Wildcard = .{ .kind = .super, .bound = string };
    try std.testing.expect(upperBound(.{ .wildcard = &extends }).eql(string));
    try std.testing.expect(lowerBound(.{ .wildcard = &extends }) == .null);
    try std.testing.expect(upperBound(.{ .wildcard = &super }).isClass(types.object_id));
    try std.testing.expect(lowerBound(.{ .wildcard = &super }).eql(string));
}
