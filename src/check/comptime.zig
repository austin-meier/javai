const std = @import("std");
const ast = @import("../syntax/ast.zig");
const checker_module = @import("checker.zig");
const generics = @import("generics.zig");
const lexer = @import("../syntax/lexer.zig");
const location = @import("../syntax/location.zig");
const tir = @import("tir.zig");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const Checker = checker_module.Checker;
const Error = checker_module.Error;
const MethodChecker = checker_module.MethodChecker;
const Operand = checker_module.Operand;
const Type = types.Type;
const TypeVar = types.TypeVar;

const max_type_depth = 10;

pub const Known = union(enum) {
    type: Type,
    field: Field,
    fields: []const Field,
    constant: *const tir.Expr,
};

pub const Field = struct {
    owner: Type,
    name: []const u8,
    index: usize,
    type: Type,
    id: tir.FieldId,
    accessor: ?tir.MethodId,
};

pub const Dependence = enum { visiting, shared, per_type };

pub const Probe = struct {
    found: bool = false,
};

pub fn isOpen(list: []const Type) bool {
    for (list) |t| if (MethodChecker.hasTypeVars(t)) return true;
    return false;
}

pub fn dependsOnType(c: *Checker, method_id: tir.MethodId) Allocator.Error!bool {
    if (!c.uses_comptime or !isCandidate(c, method_id)) return false;
    if (c.dependence.get(method_id)) |known| return known == .per_type;
    const outermost = !c.resolving_dependence;
    c.resolving_dependence = true;
    defer if (outermost) {
        c.resolving_dependence = false;
    };
    try c.dependence.put(c.arena, method_id, .visiting);
    const revisits = c.dependence_revisits;
    const found = try scanBody(c, method_id);
    const certain = found or outermost or revisits == c.dependence_revisits;
    if (certain) {
        try c.dependence.put(c.arena, method_id, if (found) .per_type else .shared);
    } else _ = c.dependence.remove(method_id);
    return found;
}

fn isCandidate(c: *const Checker, method_id: tir.MethodId) bool {
    const method = c.methods.items[method_id];
    const owner = c.classes.items[method.owner];
    if (method.type_params.len == 0 or owner.library or owner.local or c.method_fixed_vars.contains(method_id)) return false;
    const decl = c.method_decls.items[method_id];
    return decl == .method and decl.method.body != null;
}

fn scanBody(c: *Checker, method_id: tir.MethodId) Allocator.Error!bool {
    const method = c.methods.items[method_id];
    const text = c.classes.items[method.owner].source_text;
    const span = c.method_decls.items[method_id].method.body.?.span;
    if (span.end > text.len) return false;
    var tokens = lexer.Lexer.init(text[span.start..span.end]);
    var current = tokens.next();
    var calls_dependent = false;
    while (current.tag != .eof) {
        const next = tokens.next();
        defer current = next;
        if (current.tag != .identifier) continue;
        const word = text[span.start + current.loc.start .. span.start + current.loc.end];
        if (std.mem.eql(u8, word, "comptime")) return true;
        const selected = text[span.start + next.loc.end .. span.end];
        if (next.tag == .period and !std.mem.startsWith(u8, selected, "class") and checker_module.variableNamed(method.type_params, word) != null) return true;
        if (!calls_dependent) calls_dependent = try namesDependentMethod(c, word);
    }
    return calls_dependent and try probeBody(c, method_id);
}

fn namesDependentMethod(c: *Checker, name: []const u8) Allocator.Error!bool {
    for (0..c.methods.items.len) |index| {
        const id: tir.MethodId = @intCast(index);
        if (!std.mem.eql(u8, c.methods.items[index].name, name) or !isCandidate(c, id)) continue;
        if (c.dependence.get(id) == .visiting) c.dependence_revisits += 1;
        if (try dependsOnType(c, id)) return true;
    }
    return false;
}

fn probeBody(c: *Checker, method_id: tir.MethodId) Allocator.Error!bool {
    var probe: Probe = .{};
    const saved_probe = c.probe;
    const saved_specialization = c.specialization;
    const diagnostics = c.diagnostics.items.len;
    c.probe = &probe;
    c.specialization = null;
    defer {
        c.probe = saved_probe;
        c.specialization = saved_specialization;
        c.diagnostics.shrinkRetainingCapacity(diagnostics);
        c.methods.items[method_id].body = .unchecked;
    }
    try c.checkMethod(method_id);
    return probe.found;
}

pub fn requireSpecializable(mc: *MethodChecker, span: ast.Span, method_id: tir.MethodId, args: []const Type) Error!void {
    const c = mc.c;
    const method = c.methods.items[method_id];
    if (method.kind == .instance and !method.private) {
        const overridden = for (c.methods.items) |candidate| {
            if (std.mem.indexOfScalar(tir.MethodId, candidate.overrides, method_id) != null) break true;
        } else false;
        if (overridden or method.overrides.len > 0) {
            return mc.fail(span, "{s} uses comptime, so it can't override or be overridden: every call has to know exactly which version it gets", .{method.name});
        }
    }
    for (args) |arg| if (typeDepth(arg) > max_type_depth) {
        return mc.fail(span, "{s} keeps calling itself with a bigger type, so there would be no end to the versions of it", .{method.name});
    };
}

fn typeDepth(t: Type) usize {
    return switch (t) {
        .class => |class| blk: {
            var deepest: usize = 0;
            for (class.args) |arg| deepest = @max(deepest, typeDepth(arg));
            break :blk deepest + 1;
        },
        .array => |element| typeDepth(element.*) + 1,
        .wildcard => |wildcard| typeDepth(wildcard.bound),
        else => 1,
    };
}

pub fn callSite(mc: *MethodChecker, span: ast.Span) Allocator.Error![]const u8 {
    if (mc.c.called_from) |outer| return outer;
    const text = mc.c.classes.items[mc.lexicalClass()].source_text;
    const at = location.locate(text, @min(span.start, text.len));
    return std.fmt.allocPrint(mc.c.arena, "{s}:{d}:{d}", .{ mc.path, at.line, at.column });
}

pub fn requireSuperset(mc: *MethodChecker, span: ast.Span) Error!void {
    if (!mc.superset()) return mc.fail(span, "comptime needs a .javai file", .{});
}

pub fn typeNamed(mc: *MethodChecker, span: ast.Span, name: []const u8) Error!?Known {
    if (!mc.superset()) return null;
    const variable = mc.c.findTypeVar(mc.class, mc.type_names, name) orelse return null;
    if (variable.fixed) |fixed| return .{ .type = fixed };
    if (mc.c.probe) |probe| {
        probe.found = true;
        return .{ .type = .{ .type_var = variable } };
    }
    if (checker_module.variableNamed(mc.type_names, name) != null) {
        return mc.fail(span, "{s} is a type, not a value; use comptime switch ({s}), {s}.name() or {s}.fields()", .{ name, name, name, name });
    }
    return mc.fail(span, "{s} isn't known at comptime here; only a method's own type parameters are", .{name});
}

pub fn evaluate(mc: *MethodChecker, value: *const ast.Expr) Error!?Operand {
    if (!mc.superset()) return null;
    switch (value.kind) {
        .name => |name| {
            if (mc.lookupName(name.text)) |found| return switch (found) {
                .known => |known| operandOf(known),
                .local => |variable| if (variable.owner.flags.items[variable.local].type_var) try namedType(mc, value.span, name.text) else null,
                else => null,
            };
            return namedType(mc, value.span, name.text);
        },
        .call => |invocation| {
            const target = invocation.target orelse return null;
            const receiver = try evaluate(mc, target) orelse return null;
            if (receiver != .known) return null;
            return try callKnown(mc, value.span, receiver.known, invocation);
        },
        else => return null,
    }
}

fn namedType(mc: *MethodChecker, span: ast.Span, name: []const u8) Error!?Operand {
    return if (try typeNamed(mc, span, name)) |known| operandOf(known) else null;
}

fn operandOf(known: Known) Operand {
    return if (known == .constant) .{ .value = known.constant } else .{ .known = known };
}

fn callKnown(mc: *MethodChecker, span: ast.Span, known: Known, invocation: ast.Expr.Call) Error!Operand {
    const name = invocation.name.text;
    const arguments = invocation.arguments;
    const is = struct {
        fn call(actual: []const u8, count: usize, wanted: []const u8, expected: usize) bool {
            return count == expected and std.mem.eql(u8, actual, wanted);
        }
    }.call;
    switch (known) {
        .type => |t| {
            if (is(name, arguments.len, "name", 0)) return .{ .value = try textConstant(mc, span, try mc.typeName(t)) };
            if (is(name, arguments.len, "fields", 0)) return .{ .known = .{ .fields = try fieldsOf(mc, span, t) } };
            return mc.fail(span, "at comptime a type has name() and fields(), and {s}() isn't one of them", .{name});
        },
        .field => |field| {
            if (is(name, arguments.len, "name", 0)) return .{ .value = try textConstant(mc, span, field.name) };
            if (is(name, arguments.len, "index", 0)) return .{ .value = try mc.makeConstant(span, .{ .int = @intCast(field.index) }) };
            if (is(name, arguments.len, "type", 0)) return .{ .known = .{ .type = field.type } };
            if (is(name, arguments.len, "get", 1)) return .{ .value = try readField(mc, span, field, arguments[0]) };
            return mc.fail(span, "at comptime a field has name(), index(), type() and get(object), and this {s}() isn't one of them", .{name});
        },
        .fields => |fields| {
            if (is(name, arguments.len, "size", 0)) return .{ .value = try mc.makeConstant(span, .{ .int = @intCast(fields.len) }) };
            if (is(name, arguments.len, "isEmpty", 0)) return .{ .value = try mc.makeConstant(span, .{ .boolean = fields.len == 0 }) };
            return mc.fail(span, "at comptime a list of fields has size() and isEmpty(), and {s}() isn't one of them", .{name});
        },
        .constant => unreachable,
    }
}

fn textConstant(mc: *MethodChecker, span: ast.Span, text: []const u8) Error!*const tir.Expr {
    const units = std.unicode.utf8ToUtf16LeAlloc(mc.c.arena, text) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidUtf8 => return mc.fail(span, "name isn't valid UTF-8", .{}),
    };
    return mc.makeConstant(span, .{ .string = units });
}

fn fieldsOf(mc: *MethodChecker, span: ast.Span, t: Type) Error![]const Field {
    const c = mc.c;
    if (t == .type_var and c.probe != null) return &.{};
    const class = if (t == .class) c.classes.items[t.class.id] else return mc.fail(span, "{s} has no fields to list", .{try mc.typeName(t)});
    if (class.kind == .interface or class.special == .enumeration or t.class.id == types.object_id) {
        const kind = if (class.kind == .interface) "an interface" else if (class.special == .enumeration) "an enum" else "Object";
        return mc.fail(span, "{s} has no fields to list, since it's {s}; give it its own case", .{ try mc.typeName(t), kind });
    }
    var fields: std.ArrayList(Field) = .empty;
    try appendFields(mc, t, t.class.id, &fields);
    return fields.items;
}

fn appendFields(mc: *MethodChecker, t: Type, id: types.ClassId, fields: *std.ArrayList(Field)) Error!void {
    const c = mc.c;
    const class = c.classes.items[id];
    if (class.superclass) |super| if (super != types.object_id and class.special == .none) try appendFields(mc, t, super, fields);
    const s = try c.memberSubstitution(t, id);
    for (class.fields.items) |field_id| {
        const field = c.fields.items[field_id];
        if (field.static or std.mem.indexOfScalar(u8, field.name, '$') != null) continue;
        try fields.append(c.arena, .{
            .owner = t,
            .name = field.name,
            .index = fields.items.len,
            .type = generics.upperBound(try c.substitute(field.type, s)),
            .id = field_id,
            .accessor = writtenAccessor(c, id, field.name),
        });
    }
}

fn writtenAccessor(c: *const Checker, id: types.ClassId, name: []const u8) ?tir.MethodId {
    const class = c.classes.items[id];
    if (class.special != .record or !checker_module.declaresMethod(class.decl.?, name, 0)) return null;
    return c.findMethod(id, name, &.{});
}

fn readField(mc: *MethodChecker, span: ast.Span, field: Field, argument: *const ast.Expr) Error!*const tir.Expr {
    const c = mc.c;
    const object = try mc.coerce(try mc.checkExpecting(argument, field.owner), field.owner);
    if (field.accessor) |method| return mc.makeExpr(span, field.type, .{ .call = .{ .method = method, .dispatch = .special, .receiver = object, .arguments = &.{} } });
    if (c.classes.items[c.fields.items[field.id].owner].special != .record) try mc.requireFieldAccess(span, field.id);
    return mc.makeExpr(span, field.type, .{ .field = .{ .object = object, .field = field.id } });
}

pub fn constantOf(mc: *MethodChecker, value: *const tir.Expr) ?tir.Constant {
    const c = mc.c;
    switch (value.kind) {
        .unary => |unary| if (unary.op == .not) {
            const operand = constantOf(mc, unary.operand) orelse return null;
            return if (operand == .boolean) .{ .boolean = !operand.boolean } else null;
        },
        .logical => |logical| {
            const lhs = constantOf(mc, logical.lhs) orelse return null;
            if (lhs != .boolean) return null;
            return if (lhs.boolean == (logical.op == .@"or")) lhs else constantOf(mc, logical.rhs);
        },
        .call => |invocation| {
            const method = c.methods.items[invocation.method];
            const receiver = constantOf(mc, invocation.receiver orelse return null) orelse return null;
            if (method.owner != types.string_id or receiver != .string) return null;
            const text = receiver.string;
            if (std.mem.eql(u8, method.name, "length")) return .{ .int = @intCast(text.len) };
            if (std.mem.eql(u8, method.name, "isEmpty")) return .{ .boolean = text.len == 0 };
            if (invocation.arguments.len != 1) return null;
            const argument = constantOf(mc, invocation.arguments[0]) orelse return null;
            if (argument != .string) return null;
            if (std.mem.eql(u8, method.name, "equals")) return .{ .boolean = std.mem.eql(u16, text, argument.string) };
            if (std.mem.eql(u8, method.name, "startsWith")) return .{ .boolean = std.mem.startsWith(u16, text, argument.string) };
            if (std.mem.eql(u8, method.name, "endsWith")) return .{ .boolean = std.mem.endsWith(u16, text, argument.string) };
            return null;
        },
        else => {},
    }
    return mc.constantValue(value);
}

pub fn requireConstant(mc: *MethodChecker, value: *const tir.Expr) Error!*const tir.Expr {
    const constant = constantOf(mc, value) orelse
        return mc.fail(value.span, "this isn't known at comptime; only constants, types and their fields are so far", .{});
    const made = try mc.makeConstant(value.span, constant);
    return mc.create(tir.Expr{ .type = value.type, .span = value.span, .kind = made.kind });
}

pub fn checkStatement(mc: *MethodChecker, statement: *const ast.Stmt) Error!tir.Stmt {
    try requireSuperset(mc, statement.span);
    switch (statement.kind) {
        .@"if" => |branch| return checkIf(mc, branch),
        .for_each => |loop| return checkForEach(mc, statement.span, loop),
        .@"switch" => |syntax| {
            const chosen = try chooseCase(mc, statement.span, syntax);
            const saved = mc.type_names;
            mc.type_names = chosen.names;
            defer mc.type_names = saved;
            const target = mc.newTarget();
            try mc.jumps.append(mc.c.arena, .{ .label = null, .target = target, .kind = .switch_statement });
            defer _ = mc.jumps.pop();
            const body = try mc.create(tir.Stmt{ .block = try mc.checkStatements(chosen.case.body) });
            return .{ .labeled = .{ .target = target, .body = body } };
        },
        else => return mc.fail(statement.span, "comptime for goes over something known at comptime, like T.fields()", .{}),
    }
}

fn checkIf(mc: *MethodChecker, branch: ast.If) Error!tir.Stmt {
    const condition = try requireConstant(mc, try mc.checkCondition(branch.condition));
    if (condition.kind.constant.boolean) return (try mc.checkNestedStatement(branch.then)).*;
    const otherwise = branch.otherwise orelse return .{ .block = &.{} };
    return if (otherwise.kind == .@"if") checkIf(mc, otherwise.kind.@"if") else (try mc.checkNestedStatement(otherwise)).*;
}

fn checkForEach(mc: *MethodChecker, span: ast.Span, loop: ast.ForEach) Error!tir.Stmt {
    const arena = mc.c.arena;
    const iterable = try evaluate(mc, loop.iterable);
    if (iterable == null or iterable.? != .known or iterable.?.known != .fields) {
        return mc.fail(loop.iterable.span, "comptime for goes over something known at comptime, like T.fields()", .{});
    }
    if (!try checker_module.isVar(mc.c, mc.class, loop.type)) {
        return mc.fail(loop.type.span, "declare {s} with var; every field is its own type", .{loop.name.text});
    }
    const fields = iterable.?.known.fields;
    const end = mc.newTarget();
    const rounds = try arena.alloc(tir.Stmt, fields.len);
    for (fields, rounds) |field, *round| {
        const next = mc.newTarget();
        const scope_mark = mc.scope.items.len;
        defer mc.scope.shrinkRetainingCapacity(scope_mark);
        try mc.scope.append(arena, .{ .name = loop.name.text, .local = 0, .known = .{ .field = field } });
        try mc.jumps.append(arena, .{ .label = null, .target = end, .kind = .loop, .unrolled_next = next });
        defer _ = mc.jumps.pop();
        round.* = .{ .labeled = .{ .target = next, .body = try mc.checkNestedStatement(loop.body) } };
    }
    _ = span;
    return .{ .labeled = .{ .target = end, .body = try mc.create(tir.Stmt{ .block = rounds }) } };
}

pub fn checkValue(mc: *MethodChecker, span: ast.Span, value: *const ast.Expr, expected: ?Type) Error!*const tir.Expr {
    try requireSuperset(mc, span);
    if (value.kind != .@"switch") return requireConstant(mc, try mc.checkExpecting(value, expected));
    const chosen = try chooseCase(mc, span, value.kind.@"switch");
    const saved = mc.type_names;
    mc.type_names = chosen.names;
    defer mc.type_names = saved;
    const body = chosen.case.body[0];
    if (body.kind == .expr) return mc.checkExpecting(body.kind.expr, expected);
    return mc.checkSwitchValue(span, .{
        .selector = try mc.create(ast.Expr{ .span = span, .kind = .{ .literal = .{ .kind = .integer, .text = "0" } } }),
        .cases = try mc.c.arena.dupe(ast.Case, &.{.{ .labels = &.{.default}, .guard = null, .arrow = true, .body = chosen.case.body, .span = chosen.case.span }}),
    }, expected);
}

const Chosen = struct {
    case: ast.Case,
    names: []const *const TypeVar,
};

fn chooseCase(mc: *MethodChecker, span: ast.Span, syntax: ast.Switch) Error!Chosen {
    const selector = try evaluate(mc, syntax.selector) orelse Operand{ .value = try mc.checkExpression(syntax.selector) };
    const subject: Known = switch (selector) {
        .known => |known| if (known == .type) known else return mc.fail(syntax.selector.span, "comptime switch works on a type or a constant", .{}),
        .value => |value| .{ .constant = try requireConstant(mc, value) },
        else => return mc.fail(syntax.selector.span, "comptime switch works on a type or a constant", .{}),
    };
    for (syntax.cases) |case| {
        if (!case.arrow) return mc.fail(case.span, "comptime switch cases use ->", .{});
        for (case.labels) |label| {
            const names = try matchLabel(mc, subject, label) orelse continue;
            if (case.guard) |guard| if (!try guardHolds(mc, guard, names)) continue;
            return .{ .case = case, .names = names };
        }
    }
    const described = switch (subject) {
        .type => |t| try mc.typeName(t),
        else => "this value",
    };
    return mc.fail(span, "no case matches {s}; add one, or a default", .{described});
}

fn guardHolds(mc: *MethodChecker, guard: *const ast.Expr, names: []const *const TypeVar) Error!bool {
    const saved = mc.type_names;
    mc.type_names = names;
    defer mc.type_names = saved;
    return (try requireConstant(mc, try mc.checkCondition(guard))).kind.constant.boolean;
}

fn matchLabel(mc: *MethodChecker, subject: Known, label: ast.Label) Error!?[]const *const TypeVar {
    const matches = switch (label) {
        .default => true,
        .pattern => |pattern| return mc.fail(pattern.span, "comptime switch cases name a type, without a variable", .{}),
        .type => |syntax| if (subject == .type) {
            var captured: std.ArrayList(*const TypeVar) = .empty;
            if (!try matchType(mc, subject.type, syntax, &captured)) return null;
            if (captured.items.len == 0) return mc.type_names;
            return try std.mem.concat(mc.c.arena, *const TypeVar, &.{ captured.items, mc.type_names });
        } else try sameConstant(mc, subject.constant, try nameExpression(mc, syntax)),
        .expr => |value| if (subject == .type)
            return mc.fail(value.span, "this switch is on a type, so its cases name types", .{})
        else
            try sameConstant(mc, subject.constant, value),
    };
    return if (matches) mc.type_names else null;
}

fn nameExpression(mc: *MethodChecker, syntax: ast.Type) Error!*const ast.Expr {
    if (syntax.kind != .named) return mc.fail(syntax.span, "this switch is on a value, not a type", .{});
    var value: ?*const ast.Expr = null;
    for (syntax.kind.named) |segment| {
        if (segment.arguments != null) return mc.fail(syntax.span, "this switch is on a value, not a type", .{});
        value = try mc.create(ast.Expr{
            .span = segment.name.span,
            .kind = if (value) |target| .{ .field = .{ .target = target, .name = segment.name } } else .{ .name = segment.name },
        });
    }
    return value.?;
}

fn sameConstant(mc: *MethodChecker, subject: *const tir.Expr, syntax: *const ast.Expr) Error!bool {
    const label = try requireConstant(mc, try mc.coerce(try mc.checkExpression(syntax), subject.type));
    const a = subject.kind.constant;
    const b = label.kind.constant;
    if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
    return switch (a) {
        .string => |text| std.mem.eql(u16, text, b.string),
        .null => true,
        .boolean => |value| value == b.boolean,
        .char => |value| value == b.char,
        .int => |value| value == b.int,
        .long => |value| value == b.long,
        .float => |value| value == b.float,
        .double => |value| value == b.double,
    };
}

fn matchType(mc: *MethodChecker, actual: Type, syntax: ast.Type, captured: *std.ArrayList(*const TypeVar)) Error!bool {
    const c = mc.c;
    switch (syntax.kind) {
        .capture => |name| {
            try captured.append(c.arena, try mc.create(TypeVar{ .name = name.text, .fixed = generics.upperBound(actual) }));
            return true;
        },
        .array => |element| if (holdsCapture(element.*)) {
            return actual == .array and try matchType(mc, actual.array.*, element.*, captured);
        },
        .annotated => |annotated| return matchType(mc, actual, annotated.type.*, captured),
        else => {},
    }
    const wanted = try c.resolveTypeWith(mc.class, mc.type_names, syntax, .wildcards);
    if (actual.eql(wanted)) return true;
    if (wanted != .class or !actual.isReference()) return false;
    const arguments = (if (syntax.kind == .named) syntax.kind.named[syntax.kind.named.len - 1].arguments else null) orelse &.{};
    if (arguments.len == 0) return c.isSubtype(actual, wanted);
    const view = try c.asGeneric(actual, c.originOf(wanted.class.id)) orelse return false;
    const actual_args = try c.expandArgs(view);
    const wanted_args = try c.expandArgs(wanted.class);
    const inherited = actual_args.len - arguments.len;
    for (actual_args, wanted_args, 0..) |actual_arg, wanted_arg, index| {
        const argument: ?ast.Type = if (index >= inherited) arguments[index - inherited] else null;
        const matches = if (argument != null and holdsCapture(argument.?))
            try matchArgument(mc, actual_arg, argument.?, captured)
        else
            try c.contains(actual_arg, wanted_arg);
        if (!matches) return false;
    }
    return true;
}

fn matchArgument(mc: *MethodChecker, actual: Type, syntax: ast.Type, captured: *std.ArrayList(*const TypeVar)) Error!bool {
    if (syntax.kind != .wildcard) return matchType(mc, actual, syntax, captured);
    const bound = syntax.kind.wildcard.?;
    if (bound.kind == .super) return mc.fail(syntax.span, "var isn't supported after super", .{});
    return matchType(mc, generics.upperBound(actual), bound.type.*, captured);
}

fn holdsCapture(syntax: ast.Type) bool {
    return switch (syntax.kind) {
        .capture => true,
        .array => |element| holdsCapture(element.*),
        .annotated => |annotated| holdsCapture(annotated.type.*),
        .wildcard => |bound| if (bound) |given| holdsCapture(given.type.*) else false,
        .named => |segments| for (segments) |segment| {
            if (anyCapture(segment.arguments orelse &.{})) break true;
        } else false,
        .primitive => false,
    };
}

fn anyCapture(list: []const ast.Type) bool {
    for (list) |syntax| if (holdsCapture(syntax)) return true;
    return false;
}
