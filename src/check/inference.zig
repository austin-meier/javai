const std = @import("std");
const generics = @import("generics.zig");
const types = @import("types.zig");
const checker_module = @import("checker.zig");

const Allocator = std.mem.Allocator;
const Checker = checker_module.Checker;
const object_type = checker_module.object_type;
const Type = types.Type;
const TypeVar = types.TypeVar;
const Substitution = generics.Substitution;

pub const Inference = struct {
    c: *Checker,
    vars: []const *const TypeVar,
    bounds: []Bounds,
    exact: bool = false,

    const Bounds = struct {
        equal: ?Type = null,
        lower: std.ArrayList(Type) = .empty,
        upper: std.ArrayList(Type) = .empty,
    };

    const Relation = enum { argument, result, equal };

    pub fn init(c: *Checker, vars: []const *const TypeVar) Allocator.Error!Inference {
        const bounds = try c.arena.alloc(Bounds, vars.len);
        for (bounds) |*slot| slot.* = .{};
        return .{ .c = c, .vars = vars, .bounds = bounds };
    }

    fn indexOf(inference: *const Inference, t: Type) ?usize {
        if (t != .type_var) return null;
        return std.mem.indexOfScalar(*const TypeVar, inference.vars, t.type_var);
    }

    pub fn constrain(inference: *Inference, formal: Type, actual: Type, relation: Relation) Allocator.Error!void {
        const c = inference.c;
        if (actual == .null or actual == .void or !generics.mentions(formal, inference.vars)) return;
        if (inference.indexOf(formal)) |index| {
            const reference = if (actual.isPrimitive() and relation != .equal and !inference.exact) (try c.boxedType(actual)) orelse return else actual;
            const bounds = &inference.bounds[index];
            switch (relation) {
                .argument => try bounds.lower.append(c.arena, generics.upperBound(reference)),
                .result => try bounds.upper.append(c.arena, generics.upperBound(reference)),
                .equal => switch (reference) {
                    .wildcard => |wildcard| switch (wildcard.kind) {
                        .extends => try bounds.upper.append(c.arena, wildcard.bound),
                        .super => try bounds.lower.append(c.arena, wildcard.bound),
                        .unbounded => {},
                    },
                    else => if (bounds.equal == null) {
                        bounds.equal = reference;
                    },
                },
            }
            return;
        }
        switch (formal) {
            .array => |element| if (actual == .array and actual.array.isReference()) try inference.constrain(element.*, actual.array.*, relation),
            .class => |class| switch (relation) {
                .argument => {
                    const view = try c.asGeneric(actual, c.originOf(class.id)) orelse return;
                    const formal_args = try c.expandArgs(class);
                    const actual_args = try c.expandArgs(view);
                    if (actual_args.len != formal_args.len) return;
                    for (formal_args, actual_args) |formal_arg, actual_arg| try inference.constrainArgument(formal_arg, actual_arg);
                },
                .result => {
                    if (actual != .class) return;
                    const view = try c.asGeneric(formal, c.originOf(actual.class.id)) orelse return;
                    const formal_args = try c.expandArgs(view);
                    const wanted_args = try c.expandArgs(actual.class);
                    if (formal_args.len != wanted_args.len) return;
                    for (formal_args, wanted_args) |formal_arg, wanted| try inference.constrainResult(formal_arg, wanted);
                },
                .equal => {
                    if (actual != .class or c.originOf(actual.class.id) != c.originOf(class.id)) return;
                    const formal_args = try c.expandArgs(class);
                    const actual_args = try c.expandArgs(actual.class);
                    if (formal_args.len != actual_args.len) return;
                    for (formal_args, actual_args) |formal_arg, actual_arg| try inference.constrain(formal_arg, actual_arg, .equal);
                },
            },
            .wildcard => |wildcard| if (wildcard.kind != .unbounded) try inference.constrain(wildcard.bound, actual, relation),
            else => {},
        }
    }

    fn constrainArgument(inference: *Inference, formal: Type, actual: Type) Allocator.Error!void {
        if (formal != .wildcard or actual.isPrimitive()) return inference.constrain(formal, actual, .equal);
        switch (formal.wildcard.kind) {
            .unbounded => {},
            .extends => try inference.constrain(formal.wildcard.bound, generics.upperBound(actual), .argument),
            .super => if (actual != .wildcard) {
                try inference.constrain(formal.wildcard.bound, actual, .result);
            } else if (actual.wildcard.kind == .super) {
                try inference.constrain(formal.wildcard.bound, actual.wildcard.bound, .result);
            },
        }
    }

    fn constrainResult(inference: *Inference, formal: Type, wanted: Type) Allocator.Error!void {
        if (wanted != .wildcard) return inference.constrain(formal, wanted, .equal);
        switch (wanted.wildcard.kind) {
            .unbounded => {},
            .extends => try inference.constrain(formal, wanted.wildcard.bound, .result),
            .super => try inference.constrain(formal, wanted.wildcard.bound, .argument),
        }
    }

    fn lowerBound(inference: *Inference, lower: []const Type) Allocator.Error!Type {
        const c = inference.c;
        for (lower[1..]) |other| {
            if (!other.eql(lower[0])) break;
        } else return lower[0];
        var lub = (try c.boxedType(lower[0])) orelse lower[0];
        for (lower[1..]) |other| lub = try c.commonSupertype(lub, (try c.boxedType(other)) orelse other);
        return lub;
    }

    pub fn partial(inference: *Inference) Allocator.Error!Substitution {
        const c = inference.c;
        var vars: std.ArrayList(*const TypeVar) = .empty;
        var args: std.ArrayList(Type) = .empty;
        for (inference.vars, inference.bounds) |variable, bounds| {
            const known: ?Type = if (bounds.equal) |equal| equal else if (bounds.lower.items.len > 0)
                try inference.lowerBound(bounds.lower.items)
            else if (bounds.upper.items.len > 0) bounds.upper.items[0] else null;
            if (known) |value| {
                try vars.append(c.arena, variable);
                try args.append(c.arena, value);
            }
        }
        return .{ .vars = vars.items, .args = args.items };
    }

    pub fn solve(inference: *Inference, check_bounds: bool) Allocator.Error!?[]const Type {
        const c = inference.c;
        const solved = try c.arena.alloc(Type, inference.vars.len);
        const known = try c.arena.alloc(bool, inference.vars.len);
        for (inference.bounds, solved, known) |bounds, *slot, *is_known| {
            is_known.* = true;
            if (bounds.equal) |equal| {
                slot.* = equal;
            } else if (bounds.lower.items.len > 0) {
                slot.* = try inference.lowerBound(bounds.lower.items);
            } else if (bounds.upper.items.len > 0) {
                slot.* = bounds.upper.items[0];
                for (bounds.upper.items[1..]) |other| {
                    if (try c.isSubtype(other, slot.*)) slot.* = other;
                }
            } else {
                is_known.* = false;
                slot.* = object_type;
            }
        }
        const s: Substitution = .{ .vars = inference.vars, .args = solved };
        for (inference.vars, solved, known) |variable, *slot, is_known| {
            if (is_known or variable.bounds.len == 0) continue;
            const bound = variable.bounds[0];
            slot.* = if (generics.mentions(bound, inference.vars)) try c.erasure(bound) else bound;
        }
        if (!check_bounds) return solved;
        const boxed = try c.arena.alloc(Type, solved.len);
        for (solved, boxed) |value, *slot| slot.* = (try c.boxedType(value)) orelse value;
        const boxed_s: Substitution = .{ .vars = inference.vars, .args = boxed };
        for (inference.vars, solved, boxed, inference.bounds) |variable, value, reference, bounds| {
            for (variable.bounds) |bound| {
                if (!try c.isSubtype(reference, try c.substitute(bound, if (value.isPrimitive()) boxed_s else s))) return null;
            }
            for (bounds.lower.items) |lower| if (!try c.looselyCompatible(lower, value)) return null;
            for (bounds.upper.items) |upper| if (!try c.looselyCompatible(value, upper)) return null;
        }
        return solved;
    }
};
