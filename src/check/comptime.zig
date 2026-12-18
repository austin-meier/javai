const std = @import("std");
const ast = @import("../syntax/ast.zig");
const checker_module = @import("checker.zig");
const generics = @import("generics.zig");
const lexer = @import("../syntax/lexer.zig");
const location = @import("../syntax/location.zig");
const evaluate_code = @import("evaluate.zig");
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
const max_rounds = 10_000;
const max_versions = 1_000;

pub const Known = union(enum) {
    type: Type,
    field: Field,
    fields: []const Field,
    types: []const Type,
    constant: *const tir.Expr,
};

pub const CallSite = struct {
    path: []const u8,
    span: ast.Span,
    line: []const u8,
    caller: ?tir.MethodId,
};

pub const Field = struct {
    owner: Type,
    name: []const u8,
    index: usize,
    type: Type,
    id: tir.FieldId,
    accessor: ?tir.MethodId,
    accepts_null: bool,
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
    if (method.type_params.len == 0 or (owner.library and !owner.dependency and !isOwnPackage(owner.package)) or owner.local or c.method_fixed_vars.contains(method_id)) return false;
    const decl = c.method_decls.items[method_id];
    return decl == .method and decl.method.body != null;
}

pub fn isJunit(package: []const u8) bool {
    return std.mem.startsWith(u8, package, "org.junit.");
}

pub fn isOwnPackage(package: []const u8) bool {
    return std.mem.eql(u8, package, "javai") or std.mem.startsWith(u8, package, "javai.") or isJunit(package);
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

pub fn callSite(mc: *MethodChecker, span: ast.Span) Allocator.Error!CallSite {
    const c = mc.c;
    if (c.current_version) |caller| {
        var site = c.call_sites.get(caller).?;
        site.caller = caller;
        return site;
    }
    const text = c.classes.items[mc.lexicalClass()].source_text;
    const at = location.locate(text, @min(span.start, text.len));
    const line = try std.fmt.allocPrint(c.arena, "{s}:{d}:{d}", .{ mc.path, at.line, at.column });
    return .{ .path = mc.path, .span = span, .line = line, .caller = null };
}

fn reportError(mc: *MethodChecker, span: ast.Span, text: []const u8) Error {
    const c = mc.c;
    const version = c.current_version orelse return mc.fail(span, "{s}", .{text});
    if (!c.classes.items[mc.lexicalClass()].library) return mc.fail(span, "{s}", .{text});
    const site = c.call_sites.get(version).?;
    const message = try std.fmt.allocPrint(c.arena, "{s}{s}", .{ text, try containersOf(c, version) });
    const saved = c.specialization;
    c.specialization = null;
    defer c.specialization = saved;
    if (!c.alreadyNoted(site.path, site.span)) try c.note(site.path, site.span, "{s}", .{message});
    return error.CheckError;
}

fn containersOf(c: *Checker, version: tir.MethodId) Allocator.Error![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    var previous = versionType(c, version);
    var current = c.call_sites.get(version).?.caller;
    while (current) |id| : (current = c.call_sites.get(id).?.caller) {
        const container = versionType(c, id) orelse continue;
        if (previous != null and previous.?.eql(container)) continue;
        try text.print(c.arena, "{s}{s}", .{ if (text.items.len == 0) " (found in " else ", in ", try c.typeName(container) });
        previous = container;
    }
    if (text.items.len > 0) try text.append(c.arena, ')');
    return text.items;
}

fn versionType(c: *const Checker, version: tir.MethodId) ?Type {
    const fixed = c.method_fixed_vars.get(version) orelse return null;
    return if (fixed.len > 0) fixed[0].fixed else null;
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
            if (is(name, arguments.len, "simpleName", 0)) return .{ .value = try textConstant(mc, span, try simpleName(mc, t)) };
            if (is(name, arguments.len, "fields", 0)) return .{ .known = .{ .fields = try fieldsOf(mc, span, t) } };
            if (is(name, arguments.len, "permits", 0)) return .{ .known = .{ .types = try permittedTypes(mc, t) } };
            if (is(name, arguments.len, "create", 1)) return .{ .value = try createRecord(mc, span, t, arguments[0]) };
            if (t == .class and (try mc.collectMethods(t.class.id, name)).len > 0) return .{ .value = try mc.callOnClass(span, t.class.id, invocation) };
            return mc.fail(span, "at comptime a type has name(), simpleName(), fields(), permits() and create(), and {s} has no static method {s}()", .{ try mc.typeName(t), name });
        },
        .field => |field| {
            if (is(name, arguments.len, "name", 0)) return .{ .value = try textConstant(mc, span, field.name) };
            if (is(name, arguments.len, "index", 0)) return .{ .value = try mc.makeConstant(span, .{ .int = @intCast(field.index) }) };
            if (is(name, arguments.len, "type", 0)) return .{ .known = .{ .type = field.type } };
            if (is(name, arguments.len, "acceptsNull", 0)) return .{ .value = try mc.makeConstant(span, .{ .boolean = field.accepts_null }) };
            if (is(name, arguments.len, "get", 1)) return .{ .value = try readField(mc, span, field, arguments[0]) };
            return mc.fail(span, "at comptime a field has name(), index(), type(), acceptsNull() and get(object), and this {s}() isn't one of them", .{name});
        },
        .fields, .types => {
            const count = if (known == .fields) known.fields.len else known.types.len;
            if (is(name, arguments.len, "size", 0)) return .{ .value = try mc.makeConstant(span, .{ .int = @intCast(count) }) };
            if (is(name, arguments.len, "isEmpty", 0)) return .{ .value = try mc.makeConstant(span, .{ .boolean = count == 0 }) };
            return mc.fail(span, "at comptime a list of fields or types has size() and isEmpty(), and {s}() isn't one of them", .{name});
        },
        .constant => unreachable,
    }
}

fn simpleName(mc: *MethodChecker, t: Type) Error![]const u8 {
    return if (t == .class) mc.c.classes.items[mc.c.originOf(t.class.id)].name else mc.typeName(t);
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
            .accessor = try writtenAccessor(c, id, field.name),
            .accepts_null = !field.type.isPrimitive() and field.nullness != .non_null,
        });
    }
}

fn permittedTypes(mc: *MethodChecker, t: Type) Error![]const Type {
    const c = mc.c;
    var found: std.ArrayList(Type) = .empty;
    if (t == .class) try appendPermitted(c, t, &found);
    return found.items;
}

fn appendPermitted(c: *Checker, t: Type, found: *std.ArrayList(Type)) Allocator.Error!void {
    if (!try c.isSealed(t.class.id)) return;
    for (try c.permittedSubclasses(t.class.id)) |id| {
        const candidate = try c.inferFromSupertype(id, t);
        if (!try c.possibleSubtype(candidate, t.class)) continue;
        if (!c.classes.items[id].abstract) {
            for (found.items) |existing| {
                if (existing.eql(candidate)) break;
            } else try found.append(c.arena, candidate);
        }
        if (try c.isSealed(id)) try appendPermitted(c, candidate, found);
    }
}

fn createRecord(mc: *MethodChecker, span: ast.Span, t: Type, argument: *const ast.Expr) Error!*const tir.Expr {
    const c = mc.c;
    if (t != .class or c.classes.items[t.class.id].special != .record) {
        return mc.fail(span, "create() makes records, and {s} isn't one", .{try mc.typeName(t)});
    }
    const lambda = if (argument.kind == .lambda) argument.kind.lambda else return mc.fail(argument.span, "create() takes a lambda that gives each field its value, like field -> read(field.name())", .{});
    if (lambda.params != .inferred or lambda.params.inferred.len != 1 or lambda.body != .expr) {
        return mc.fail(argument.span, "create() takes a lambda with one parameter and a single expression, like field -> read(field.name())", .{});
    }
    const fields = try fieldsOf(mc, span, t);
    const values = try c.arena.alloc(*const tir.Expr, fields.len);
    for (fields, values) |field, *value| {
        const scope_mark = mc.scope.items.len;
        defer mc.scope.shrinkRetainingCapacity(scope_mark);
        try mc.scope.append(c.arena, .{ .name = lambda.params.inferred[0].text, .local = 0, .known = .{ .field = field } });
        value.* = try mc.coerce(try mc.checkExpecting(lambda.body.expr, field.type), field.type);
    }
    const hidden = try mc.closureArguments(span, t.class.id, null);
    return mc.makeExpr(span, t, .{ .new_object = .{
        .class = t.class.id,
        .constructor = canonicalConstructor(c, t.class.id, fields),
        .arguments = try std.mem.concat(c.arena, *const tir.Expr, &.{ hidden, values }),
        .runtime = if (c.classes.items[t.class.id].type_params.len > 0) try mc.runtimeType(span, t) else null,
    } });
}

fn canonicalConstructor(c: *const Checker, id: types.ClassId, fields: []const Field) tir.MethodId {
    for (c.classes.items[id].methods.items) |method_id| {
        const method = c.methods.items[method_id];
        if (method.kind != .constructor or method.params.len != fields.len) continue;
        for (method.params, fields) |param, field| {
            if (!param.eql(c.fields.items[field.id].type)) break;
        } else return method_id;
    }
    unreachable;
}

fn writtenAccessor(c: *Checker, id: types.ClassId, name: []const u8) Allocator.Error!?tir.MethodId {
    const class = c.classes.items[id];
    if (class.special != .record or !checker_module.declaresMethod((try c.declOf(id)).?, name, 0)) return null;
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

fn isEnumConstant(mc: *const MethodChecker, value: *const tir.Expr) bool {
    if (value.kind != .static_field) return false;
    const c = mc.c;
    const field = c.fields.items[value.kind.static_field];
    const owner = c.classes.items[field.owner];
    return owner.special == .enumeration and c.field_final.items[value.kind.static_field] and field.type.isClass(field.owner);
}

pub fn requireConstant(mc: *MethodChecker, value: *const tir.Expr) Error!*const tir.Expr {
    if (value.kind == .baked or isEnumConstant(mc, value)) return value;
    const constant = constantOf(mc, value) orelse return evaluate_code.evaluate(mc, value);
    const made = try mc.makeConstant(value.span, constant);
    return mc.create(tir.Expr{ .type = value.type, .span = value.span, .kind = made.kind });
}

pub fn checkStatement(mc: *MethodChecker, statement: *const ast.Stmt) Error!tir.Stmt {
    try requireSuperset(mc, statement.span);
    switch (statement.kind) {
        .@"if" => |branch| return checkIf(mc, branch),
        .for_each => |loop| return checkForEach(mc, statement.span, loop),
        .@"for" => |loop| return checkFor(mc, statement.span, loop),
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
        else => unreachable,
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
    const any_type = try checker_module.isVar(mc.c, mc.class, loop.type);
    if (try typesIn(mc, loop.iterable)) |list| return eachType(mc, loop, any_type, list);
    const rounds = if (try fieldsIn(mc, loop.iterable)) |fields| blk: {
        if (!any_type) return mc.fail(loop.type.span, "declare {s} with var; every field is its own type", .{loop.name.text});
        const list = try arena.alloc(Known, fields.len);
        for (fields, list) |field, *slot| slot.* = .{ .field = field };
        break :blk list;
    } else blk: {
        const values = try valuesIn(mc, loop.iterable);
        const list = try arena.alloc(Known, values.len);
        const declared: ?Type = if (any_type) null else try mc.resolveType(loop.type);
        for (values, list) |value, *slot| {
            slot.* = .{ .constant = if (declared) |t| try requireConstant(mc, try mc.coerce(value, t)) else value };
        }
        break :blk list;
    };
    var unrolled = try Unrolled.start(mc);
    defer unrolled.finish();
    for (rounds) |known| {
        const scope_mark = mc.scope.items.len;
        defer mc.scope.shrinkRetainingCapacity(scope_mark);
        try mc.scope.append(arena, .{ .name = loop.name.text, .local = 0, .known = known });
        if (!try unrolled.round(loop.body)) break;
    }
    _ = span;
    return unrolled.statement();
}

fn fieldsIn(mc: *MethodChecker, value: *const ast.Expr) Error!?[]const Field {
    const operand = try evaluate(mc, value) orelse return null;
    return if (operand == .known and operand.known == .fields) operand.known.fields else null;
}

fn typesIn(mc: *MethodChecker, value: *const ast.Expr) Error!?[]const Type {
    const operand = try evaluate(mc, value) orelse return null;
    return if (operand == .known and operand.known == .types) operand.known.types else null;
}

fn eachType(mc: *MethodChecker, loop: ast.ForEach, any_type: bool, list: []const Type) Error!tir.Stmt {
    if (!any_type) return mc.fail(loop.type.span, "declare {s} with var; it stands for a different type every time", .{loop.name.text});
    const saved = mc.type_names;
    defer mc.type_names = saved;
    var unrolled = try Unrolled.start(mc);
    defer unrolled.finish();
    for (list) |t| {
        mc.type_names = saved;
        try nameType(mc, loop.name.text, t);
        if (!try unrolled.round(loop.body)) break;
    }
    return unrolled.statement();
}

pub fn nameType(mc: *MethodChecker, name: []const u8, t: Type) Allocator.Error!void {
    const arena = mc.c.arena;
    const variable = try arena.create(TypeVar);
    variable.* = .{ .name = name, .fixed = t };
    mc.type_names = try std.mem.concat(arena, *const TypeVar, &.{ &.{variable}, mc.type_names });
}

fn valuesIn(mc: *MethodChecker, syntax: *const ast.Expr) Error![]const *const tir.Expr {
    const c = mc.c;
    const list = try mc.checkExpression(syntax);
    if (list.type == .array) {
        const known = try requireConstant(mc, list);
        return try evaluate_code.elementsOf(mc, known, list.type.array.*) orelse mc.fail(syntax.span, "this is null", .{});
    }
    const iterable = try c.findClassByQualifiedName("java.lang.Iterable") orelse unreachable;
    const collection = try c.findClassByQualifiedName("java.util.Collection") orelse unreachable;
    const view = try c.asGeneric(list.type, iterable);
    if (view == null or try c.asGeneric(list.type, collection) == null) {
        return mc.fail(syntax.span, "comptime for goes over an array, a collection or T.fields(), not {s}", .{try mc.typeName(list.type)});
    }
    const class = (try c.receiverClass(list.type)).?;
    for (try mc.collectMethods(class, "toArray")) |method_id| {
        const method = c.methods.items[method_id];
        if (method.params.len != 0) continue;
        const dispatch: tir.Dispatch = if (c.classes.items[method.owner].kind == .interface) .interface else .virtual;
        const array = try mc.makeExpr(syntax.span, method.return_type, .{ .call = .{ .method = method_id, .dispatch = dispatch, .receiver = list, .arguments = &.{} } });
        const element = generics.upperBound((try c.expandArgs(view.?))[0]);
        return (try evaluate_code.elementsOf(mc, try requireConstant(mc, array), element)).?;
    }
    unreachable;
}

const Unrolled = struct {
    mc: *MethodChecker,
    end: tir.TargetId,
    rounds: std.ArrayList(tir.Stmt) = .empty,

    fn start(mc: *MethodChecker) Error!Unrolled {
        const end = mc.newTarget();
        try mc.jumps.append(mc.c.arena, .{ .label = null, .target = end, .kind = .loop, .unrolled_next = end });
        return .{ .mc = mc, .end = end };
    }

    fn finish(unrolled: *Unrolled) void {
        _ = unrolled.mc.jumps.pop();
    }

    fn round(unrolled: *Unrolled, body: *const ast.Stmt) Error!bool {
        const mc = unrolled.mc;
        const next = mc.newTarget();
        mc.jumps.items[mc.jumps.items.len - 1].unrolled_next = next;
        const checked = try mc.checkNestedStatement(body);
        try unrolled.rounds.append(mc.c.arena, .{ .labeled = .{ .target = next, .body = checked } });
        return switch (endingOf(checked.*)) {
            .falls_through => true,
            .leaves => false,
            .jumps => |target| target == next,
        };
    }

    fn statement(unrolled: *const Unrolled) Error!tir.Stmt {
        return .{ .labeled = .{ .target = unrolled.end, .body = try unrolled.mc.create(tir.Stmt{ .block = unrolled.rounds.items }) } };
    }
};

fn checkFor(mc: *MethodChecker, span: ast.Span, loop: ast.For) Error!tir.Stmt {
    const scope_mark = mc.scope.items.len;
    defer mc.scope.shrinkRetainingCapacity(scope_mark);
    for (loop.init) |init| switch (init.kind) {
        .local => |local| _ = try mc.declareConstants(local),
        else => return mc.fail(init.span, "declare the loop variable in the comptime for itself", .{}),
    };
    const condition = loop.condition orelse return mc.fail(span, "a comptime for needs a condition, or it never ends", .{});
    var unrolled = try Unrolled.start(mc);
    defer unrolled.finish();
    while ((try requireConstant(mc, try mc.checkCondition(condition))).kind.constant.boolean) {
        if (unrolled.rounds.items.len == max_rounds) return mc.fail(span, "this comptime for is still going after {d} rounds", .{max_rounds});
        if (!try unrolled.round(loop.body)) break;
        for (loop.update) |update| try updateVariable(mc, scope_mark, update);
    }
    return unrolled.statement();
}

fn updateVariable(mc: *MethodChecker, scope_mark: usize, update: *const ast.Expr) Error!void {
    const target: *const ast.Expr, const op: ?ast.Expr.BinaryOp, const operand: *const ast.Expr = switch (update.kind) {
        .unary => |unary| .{ unary.operand, switch (unary.op) {
            .pre_increment, .post_increment => .add,
            .pre_decrement, .post_decrement => .subtract,
            else => return mc.fail(update.span, "a comptime for can only update its own variable", .{}),
        }, try mc.create(ast.Expr{ .span = update.span, .kind = .{ .literal = .{ .kind = .integer, .text = "1" } } }) },
        .assign => |assign| .{ assign.target, if (assign.op == .assign) null else std.meta.stringToEnum(ast.Expr.BinaryOp, @tagName(assign.op)).?, assign.value },
        else => return mc.fail(update.span, "a comptime for can only update its own variable", .{}),
    };
    const name = if (target.kind == .name) target.kind.name.text else "";
    for (mc.scope.items[scope_mark..]) |*binding| {
        if (!std.mem.eql(u8, binding.name, name)) continue;
        const current = binding.known.?.constant;
        const value = if (op) |operator| blk: {
            const combined = try mc.checkExpression(try mc.create(ast.Expr{ .span = update.span, .kind = .{ .binary = .{ .op = operator, .lhs = target, .rhs = operand } } }));
            break :blk try mc.convert(combined, current.type);
        } else try mc.coerce(try mc.checkExpression(operand), current.type);
        binding.known = .{ .constant = try requireConstant(mc, value) };
        return;
    }
    return mc.fail(update.span, "a comptime for can only update its own variable", .{});
}

const Ending = union(enum) {
    falls_through,
    leaves,
    jumps: tir.TargetId,
};

pub fn endsHere(statement: tir.Stmt) bool {
    return endingOf(statement) != .falls_through;
}

fn endingOf(statement: tir.Stmt) Ending {
    switch (statement) {
        .@"return", .throw => return .leaves,
        .@"break", .@"continue" => |target| return .{ .jumps = target },
        .yield => |yielded| return .{ .jumps = yielded.target },
        .block => |list| return if (list.len > 0) endingOf(list[list.len - 1]) else .falls_through,
        .@"if" => |branch| {
            const otherwise = branch.otherwise orelse return .falls_through;
            return if (endingOf(branch.then.*) == .leaves and endingOf(otherwise.*) == .leaves) .leaves else .falls_through;
        },
        .labeled => |labeled| {
            const ending = endingOf(labeled.body.*);
            return if (ending == .leaves and !jumpsTo(labeled.body.*, labeled.target)) .leaves else .falls_through;
        },
        else => return .falls_through,
    }
}

fn jumpsTo(statement: tir.Stmt, target: tir.TargetId) bool {
    return switch (statement) {
        .@"break", .@"continue" => |found| found == target,
        .block => |list| anyJumpsTo(list, target),
        .@"if" => |branch| jumpsTo(branch.then.*, target) or (branch.otherwise != null and jumpsTo(branch.otherwise.?.*, target)),
        .loop => |loop| jumpsTo(loop.body.*, target),
        .labeled => |labeled| jumpsTo(labeled.body.*, target),
        .@"try" => |attempt| anyJumpsTo(attempt.body, target) or anyJumpsTo(attempt.finally orelse &.{}, target) or for (attempt.catches) |clause| {
            if (anyJumpsTo(clause.body, target)) break true;
        } else false,
        .@"switch" => |choice| for (choice.cases) |case| {
            if (anyJumpsTo(case.body, target)) break true;
        } else false,
        else => false,
    };
}

fn anyJumpsTo(list: []const tir.Stmt, target: tir.TargetId) bool {
    for (list) |statement| if (jumpsTo(statement, target)) return true;
    return false;
}

pub const Version = struct {
    origin: tir.MethodId,
    values: []const ?*const tir.Expr,
    method: tir.MethodId,
};

pub fn hasComptimeParams(c: *const Checker, method_id: tir.MethodId) bool {
    for (parametersOf(c, method_id)) |param| if (param.modifiers.flags.@"comptime") return true;
    return false;
}

fn parametersOf(c: *const Checker, method_id: tir.MethodId) []const ast.Param {
    const decl = c.method_decls.items[method_id];
    return if (decl == .method) decl.method.params else &.{};
}

pub fn versionFor(mc: *MethodChecker, span: ast.Span, method_id: tir.MethodId, params: []const Type, arguments: []*const tir.Expr) Error!tir.MethodId {
    const c = mc.c;
    const method = c.methods.items[method_id];
    if (method.abstract) return mc.fail(span, "{s} has a comptime parameter, so it can't be abstract", .{method.name});
    if (c.classes.items[method.owner].local) return mc.fail(span, "comptime parameters in a local class aren't supported yet", .{});
    try requireSpecializable(mc, span, method_id, &.{});
    const declared = parametersOf(c, method_id);
    const values = try c.arena.alloc(?*const tir.Expr, declared.len);
    for (declared, values, 0..) |param, *slot, index| {
        slot.* = null;
        if (!param.modifiers.flags.@"comptime") continue;
        if (param.variadic) return mc.fail(span, "a comptime parameter can't be varargs", .{});
        const value = try requireConstant(mc, try mc.coerce(arguments[index], params[index]));
        if (value.kind != .constant and value.kind != .static_field) {
            return mc.fail(arguments[index].span, "a comptime parameter takes a number, boolean, char, string or enum constant, not {s}", .{try mc.typeName(value.type)});
        }
        arguments[index] = value;
        slot.* = value;
    }
    var versions: usize = 0;
    for (c.versions.items) |version| {
        if (version.origin != method_id) continue;
        if (sameValues(version.values, values)) return version.method;
        versions += 1;
    }
    if (versions == max_versions) return mc.fail(span, "{s} already has {d} versions and keeps asking for more; does it ever stop calling itself?", .{ method.name, max_versions });
    var copy = method;
    copy.name = try std.fmt.allocPrint(c.arena, "{s}<{s}>", .{ method.name, try valuesText(mc, declared, values, false) });
    copy.body = .unchecked;
    const id: tir.MethodId = @intCast(c.methods.items.len);
    try c.addMethod(method.owner, copy, c.method_decls.items[method_id]);
    try c.versions.append(c.arena, .{ .origin = method_id, .values = values, .method = id });
    try c.version_notes.put(c.arena, id, try valuesText(mc, declared, values, true));
    if (c.method_fixed_vars.get(method_id)) |fixed| try c.method_fixed_vars.put(c.arena, id, fixed);
    try c.call_sites.put(c.arena, id, try callSite(mc, span));
    try c.pending_methods.append(c.arena, id);
    return id;
}

fn sameValues(a: []const ?*const tir.Expr, b: []const ?*const tir.Expr) bool {
    for (a, b) |left, right| if (left) |value| if (!sameKnown(value, right.?)) return false;
    return true;
}

fn valuesText(mc: *MethodChecker, params: []const ast.Param, values: []const ?*const tir.Expr, named: bool) Error![]const u8 {
    const c = mc.c;
    var text: std.Io.Writer.Allocating = .init(c.arena);
    const w = &text.writer;
    for (params, values) |param, slot| {
        const value = slot orelse continue;
        if (text.written().len > 0) w.writeAll(", ") catch return error.OutOfMemory;
        if (named) w.print("{s} = ", .{param.name.text}) catch return error.OutOfMemory;
        (switch (value.kind) {
            .static_field => |field| w.writeAll(c.fields.items[field].name),
            .constant => |constant| switch (constant) {
                .string => |units| w.print("\"{f}\"", .{std.unicode.fmtUtf16Le(units)}),
                .char => |unit| w.print("'{f}'", .{std.unicode.fmtUtf16Le(&.{unit})}),
                .null => w.writeAll("null"),
                inline else => |number| w.print("{}", .{number}),
            },
            else => unreachable,
        }) catch return error.OutOfMemory;
    }
    return text.written();
}

pub fn bindParameters(mc: *MethodChecker, method_id: tir.MethodId) Allocator.Error!void {
    for (mc.c.versions.items) |version| {
        if (version.method != method_id) continue;
        for (parametersOf(mc.c, method_id), version.values) |param, slot| {
            const value = slot orelse continue;
            try mc.scope.append(mc.c.arena, .{ .name = param.name.text, .local = 0, .known = .{ .constant = value } });
        }
        return;
    }
}

pub fn isVersion(c: *const Checker, method_id: tir.MethodId) bool {
    return c.version_notes.contains(method_id);
}

pub fn callHelper(mc: *MethodChecker, span: ast.Span, name: []const u8, argument: *const tir.Expr) Error!?*const tir.Expr {
    const known = try requireConstant(mc, argument);
    if (known.kind != .constant or known.kind.constant != .string) return null;
    const text = std.unicode.utf16LeToUtf8Alloc(mc.c.arena, known.kind.constant.string) catch return null;
    if (std.mem.eql(u8, name, "error")) return reportError(mc, span, text);
    if (!std.mem.eql(u8, name, "embed")) return null;
    var parts = std.mem.splitAny(u8, text, "/\\");
    while (parts.next()) |part| if (std.mem.eql(u8, part, "..")) {
        return mc.fail(argument.span, "embed only reads files next to this one or below it", .{});
    };
    if (std.fs.path.isAbsolute(text)) return mc.fail(argument.span, "embed only reads files next to this one or below it", .{});
    const content = try readInput(mc, text) orelse return mc.fail(argument.span, "can't embed {s}: there's no such file", .{text});
    if (!std.unicode.utf8ValidateSlice(content)) return mc.fail(argument.span, "can't embed {s}: it isn't UTF-8 text", .{text});
    return try textConstant(mc, span, content);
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
    const constants = if (subject.type == .class) mc.c.classes.items[subject.type.class.id] else null;
    if (constants != null and constants.?.special == .enumeration and syntax.kind == .name) {
        const field = mc.c.findField(subject.type.class.id, syntax.kind.name.text) orelse
            return mc.fail(syntax.span, "{s} has no constant {s}", .{ constants.?.name, syntax.kind.name.text });
        return subject.kind == .static_field and subject.kind.static_field == field;
    }
    return sameKnown(subject, try requireConstant(mc, try mc.coerce(try mc.checkExpression(syntax), subject.type)));
}

fn sameKnown(subject: *const tir.Expr, label: *const tir.Expr) bool {
    if (subject.kind == .static_field) return label.kind == .static_field and label.kind.static_field == subject.kind.static_field;
    if (subject.kind != .constant or label.kind != .constant) return false;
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
        .float => |value| @as(u32, @bitCast(value)) == @as(u32, @bitCast(b.float)),
        .double => |value| @as(u64, @bitCast(value)) == @as(u64, @bitCast(b.double)),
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

fn readInput(mc: *MethodChecker, name: []const u8) Error!?[]const u8 {
    const beside = std.fs.path.dirname(mc.path) orelse ".";
    if (try readFrom(mc, beside, name)) |content| return content;
    const roots = mc.c.roots orelse return null;
    for (roots.inputs) |input| {
        const folder = std.mem.trimEnd(u8, input, "/");
        if (!std.mem.startsWith(u8, name, folder)) continue;
        if (name.len > folder.len and name[folder.len] != '/') continue;
        return readFrom(mc, roots.project orelse ".", name);
    }
    return null;
}

fn readFrom(mc: *MethodChecker, directory: []const u8, name: []const u8) Error!?[]const u8 {
    const path = try std.fs.path.join(mc.c.arena, &.{ directory, name });
    return std.Io.Dir.cwd().readFileAlloc(mc.c.io, path, mc.c.arena, .unlimited) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => null,
    };
}
