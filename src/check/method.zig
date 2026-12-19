const std = @import("std");
const ast = @import("../syntax/ast.zig");
const comptime_eval = @import("comptime.zig");
const generics = @import("generics.zig");
const lexer = @import("../syntax/lexer.zig");
const literals = @import("literals.zig");
const tir = @import("tir.zig");
const types = @import("types.zig");
const checker_module = @import("checker.zig");
const Inference = @import("inference.zig").Inference;

const Allocator = std.mem.Allocator;
const Checker = checker_module.Checker;
const primitivePattern = checker_module.primitivePattern;
const referenceArgs = checker_module.referenceArgs;
const CheckedPattern = checker_module.CheckedPattern;
const Source = checker_module.Source;
const Cover = checker_module.Cover;
const sameTypes = checker_module.sameTypes;
const Closure = checker_module.Closure;
const Capture = checker_module.Capture;
const string_type = checker_module.string_type;
const object_type = checker_module.object_type;
const Error = checker_module.Error;
const Diagnostic = checker_module.Diagnostic;
const LocalFlags = checker_module.LocalFlags;
const Type = types.Type;
const ClassId = types.ClassId;
const TypeVar = types.TypeVar;
const Substitution = generics.Substitution;

pub const Operand = union(enum) {
    value: *const tir.Expr,
    class: ClassId,
    package: []const u8,
    known: comptime_eval.Known,
};

const Binding = struct {
    name: []const u8,
    local: tir.LocalId,
    class: ?ClassId = null,
    known: ?comptime_eval.Known = null,
};

const JumpKind = enum { loop, switch_statement, switch_expression, label };

const Jump = struct {
    label: ?[]const u8,
    target: tir.TargetId,
    kind: JumpKind,
    yields: ?*std.ArrayList(*tir.Yield) = null,
    expected: ?Type = null,
    unrolled_next: ?tir.TargetId = null,
};

const VariableTarget = struct {
    target: tir.Target,
    type: Type,
};

pub const MethodChecker = struct {
    c: *Checker,
    class: ClassId,
    path: []const u8,
    return_type: Type,
    static_context: bool,
    locals: std.ArrayList(tir.Local) = .empty,
    scope: std.ArrayList(Binding) = .empty,
    jumps: std.ArrayList(Jump) = .empty,
    target_count: u32 = 0,
    param_count: u32 = 0,
    type_params: []const *const TypeVar = &.{},
    type_names: []const *const TypeVar = &.{},
    parent: ?*MethodChecker = null,
    flags: std.ArrayList(LocalFlags) = .empty,
    lambda: bool = false,
    method_name: []const u8 = "",
    inferred_returns: ?*std.ArrayList(Type) = null,
    type_locals: []const tir.LocalId = &.{},

    pub fn start(c: *Checker, class: ClassId, path: []const u8, method: tir.Method, parent: ?*MethodChecker) Allocator.Error!MethodChecker {
        var mc: MethodChecker = .{
            .c = c,
            .class = class,
            .path = path,
            .return_type = method.return_type,
            .static_context = method.kind == .static,
            .type_params = method.type_params,
            .type_names = method.type_params,
            .parent = parent,
            .method_name = method.name,
        };
        if (!mc.static_context) {
            try mc.locals.append(c.arena, .{ .name = "this", .type = try c.thisType(class) });
            try mc.flags.append(c.arena, .{});
            mc.param_count = 1;
        }
        return mc;
    }

    pub fn declareTypeParams(mc: *MethodChecker) Allocator.Error!void {
        const locals = try mc.c.arena.alloc(tir.LocalId, mc.type_params.len);
        for (mc.type_params, locals) |variable, *slot| {
            slot.* = try mc.declareLocal(variable.name, .int);
            mc.flags.items[slot.*].type_var = true;
        }
        mc.type_locals = locals;
        mc.param_count = @intCast(mc.locals.items.len);
    }

    pub fn hasTypeVars(t: Type) bool {
        return switch (t) {
            .type_var => true,
            .class => |class| for (class.args) |arg| {
                if (hasTypeVars(arg)) break true;
            } else false,
            .array => |element| hasTypeVars(element.*),
            .wildcard => |wildcard| wildcard.kind != .unbounded and hasTypeVars(wildcard.bound),
            else => false,
        };
    }

    pub fn runtimeType(mc: *MethodChecker, span: ast.Span, t: Type) Error!tir.RuntimeType {
        if (!hasTypeVars(t)) return .{ .fixed = t };
        switch (t) {
            .type_var => |variable| return .{ .dynamic = try mc.typeVarValue(span, variable) },
            .wildcard => return mc.runtimeType(span, generics.upperBound(t)),
            .array => |element| {
                const inner = try mc.c.arena.create(tir.RuntimeType);
                inner.* = try mc.runtimeType(span, element.*);
                return .{ .array = inner };
            },
            .class => |class| {
                const args = try mc.c.arena.alloc(tir.RuntimeType, class.args.len);
                for (class.args, args) |arg, *slot| slot.* = try mc.runtimeType(span, arg);
                return .{ .instantiate = .{ .class = class.id, .args = args } };
            },
            else => return .{ .fixed = t },
        }
    }

    fn runtimeTypes(mc: *MethodChecker, span: ast.Span, list: []const Type) Error![]const tir.RuntimeType {
        const result = try mc.c.arena.alloc(tir.RuntimeType, list.len);
        for (list, result) |t, *slot| slot.* = try mc.runtimeType(span, t);
        return result;
    }

    fn typeVarValue(mc: *MethodChecker, span: ast.Span, variable: *const TypeVar) Error!*const tir.Expr {
        var checker: ?*MethodChecker = mc;
        while (checker) |current| : (checker = current.parent) {
            const index = std.mem.indexOfScalar(*const TypeVar, current.type_params, variable) orelse continue;
            if (index < current.type_locals.len) return mc.readVariable(span, current, current.type_locals[index]);
        }
        var class: ?ClassId = mc.thisClass();
        while (class) |id| : (class = if (mc.c.classes.items[id].closure) |closure| closure.outer else null) {
            if (std.mem.indexOfScalar(*const TypeVar, mc.c.classes.items[id].type_params, variable) == null) continue;
            const object = try mc.outerThis(span, id, "type variable");
            return mc.makeExpr(span, .int, .{ .type_arg = .{ .object = object, .variable = variable } });
        }
        return mc.fail(span, "type variable {s} isn't available at runtime here", .{variable.name});
    }

    pub fn superset(mc: *const MethodChecker) bool {
        return mc.c.classes.items[mc.lexicalClass()].superset;
    }

    pub fn declareHiddenParams(mc: *MethodChecker) Allocator.Error!void {
        const closure = mc.c.classes.items[mc.class].closure orelse return;
        if (closure.outer) |outer| _ = try mc.hiddenLocal(try mc.c.thisType(outer));
        for (closure.captures.items) |capture| _ = try mc.hiddenLocal(mc.c.fields.items[capture.field].type);
        mc.param_count = @intCast(mc.locals.items.len);
    }

    fn hiddenParamReads(mc: *MethodChecker, span: ast.Span) Allocator.Error![]*const tir.Expr {
        const closure = mc.c.classes.items[mc.class].closure orelse return &.{};
        const reads = try mc.c.arena.alloc(*const tir.Expr, closure.hiddenCount());
        for (reads, 0..) |*slot, index| {
            const local: tir.LocalId = @intCast(index + 1);
            slot.* = try mc.makeExpr(span, mc.locals.items[local].type, .{ .local = local });
        }
        return reads;
    }

    pub fn closureFieldAssignments(mc: *MethodChecker, span: ast.Span, statements: *std.ArrayList(tir.Stmt)) Allocator.Error!void {
        const closure = mc.c.classes.items[mc.class].closure orelse return;
        var fields: std.ArrayList(tir.FieldId) = .empty;
        if (closure.outer_field) |field| try fields.append(mc.c.arena, field);
        for (closure.captures.items) |capture| try fields.append(mc.c.arena, capture.field);
        const self = try mc.makeExpr(span, mc.locals.items[0].type, .{ .local = 0 });
        for (fields.items, 0..) |field_id, index| {
            const local: tir.LocalId = @intCast(index + 1);
            const value = try mc.makeExpr(span, mc.locals.items[local].type, .{ .local = local });
            try statements.append(mc.c.arena, .{ .expr = try mc.makeExpr(span, value.type, .{ .assign = .{
                .target = .{ .field = .{ .object = self, .field = field_id } },
                .value = value,
            } }) });
        }
    }

    pub fn resolveType(mc: *MethodChecker, syntax: ast.Type) Error!Type {
        return mc.c.resolveTypeIn(mc.class, mc.type_names, syntax);
    }

    fn resolveDeclared(mc: *MethodChecker, modifiers: ast.Modifiers, syntax: ast.Type) Error!Type {
        return mc.c.resolveDeclared(mc.class, mc.type_names, modifiers, syntax);
    }

    pub fn declareParams(mc: *MethodChecker, params: []const ast.Param) Allocator.Error!void {
        for (params) |param| {
            const declared = mc.resolveDeclared(param.modifiers, param.type) catch object_type;
            const param_type = if (param.variadic) try mc.c.arrayOf(declared, 1) else declared;
            _ = try mc.declareLocal(param.name.text, param_type);
        }
        mc.param_count = @intCast(mc.locals.items.len);
    }

    pub fn checkBody(mc: *MethodChecker, decl: *const ast.Method, statements: []const ast.Stmt) Allocator.Error![]const tir.Stmt {
        const checked = try mc.checkStatements(statements);
        if (!decl.modifiers.flags.synchronized) return checked;
        return mc.synchronizedBody(decl.span, checked) catch |err| switch (err) {
            error.CheckError => checked,
            error.OutOfMemory => error.OutOfMemory,
        };
    }

    fn synchronizedBody(mc: *MethodChecker, span: ast.Span, checked: []const tir.Stmt) Error![]const tir.Stmt {
        const lock = if (mc.static_context) try mc.ownClassLiteral(span) else try mc.thisExpr(span);
        return mc.synchronize(span, lock, checked);
    }

    fn ownClassLiteral(mc: *MethodChecker, span: ast.Span) Error!*const tir.Expr {
        const c = mc.c;
        const class_id = try c.findClassByQualifiedName("java.lang.Class") orelse return mc.fail(span, "java.lang.Class is missing", .{});
        const erased = try c.erasureWithWildcards(Type.of(mc.class));
        const literal_type: Type = .{ .class = .{ .id = class_id, .args = try c.arena.dupe(Type, &.{erased}) } };
        return mc.makeExpr(span, literal_type, .{ .class_literal = try mc.runtimeType(span, erased) });
    }

    fn synchronize(mc: *MethodChecker, span: ast.Span, lock: *const tir.Expr, body: []const tir.Stmt) Error![]const tir.Stmt {
        const c = mc.c;
        const runtime = try c.findClassByQualifiedName("java.lang.JavaiRuntime") orelse return mc.fail(span, "java.lang.JavaiRuntime is missing", .{});
        const enter = c.findMethod(runtime, "monitorEnter", &.{object_type}) orelse return mc.fail(span, "JavaiRuntime.monitorEnter is missing", .{});
        const exit = c.findMethod(runtime, "monitorExit", &.{object_type}) orelse return mc.fail(span, "JavaiRuntime.monitorExit is missing", .{});
        const local = try mc.hiddenLocal(lock.type);
        const entering = try mc.makeExpr(span, lock.type, .{ .local = local });
        const leaving = try mc.makeExpr(span, lock.type, .{ .local = local });
        return c.arena.dupe(tir.Stmt, &.{
            .{ .local = .{ .local = local, .value = lock } },
            .{ .expr = try mc.callStatic(span, enter, &.{entering}) },
            .{ .@"try" = .{
                .body = body,
                .catches = &.{},
                .finally = try c.arena.dupe(tir.Stmt, &.{.{ .expr = try mc.callStatic(span, exit, &.{leaving}) }}),
            } },
        });
    }

    pub fn finish(mc: *MethodChecker, statements: []const tir.Stmt) Allocator.Error!tir.Code {
        for (mc.flags.items) |flags| {
            const span = flags.captured_at orelse continue;
            const effectively_final = if (flags.initialized) flags.assignments == 0 else flags.assignments <= 1;
            if (effectively_final) continue;
            const from = if (flags.captured_by_lambda) "a lambda expression" else "an inner class";
            try mc.c.note(mc.path, span, "local variables referenced from {s} must be final or effectively final", .{from});
        }
        return .{
            .locals = mc.locals.items,
            .param_count = mc.param_count,
            .statements = statements,
            .target_count = mc.target_count,
        };
    }

    pub fn fail(mc: *MethodChecker, span: ast.Span, comptime format: []const u8, args: anytype) Error {
        try mc.c.note(mc.path, span, format, args);
        return error.CheckError;
    }

    pub fn create(mc: *MethodChecker, value: anytype) Allocator.Error!*@TypeOf(value) {
        const pointer = try mc.c.arena.create(@TypeOf(value));
        pointer.* = value;
        return pointer;
    }

    pub fn makeExpr(mc: *MethodChecker, span: ast.Span, t: Type, kind: tir.Expr.Kind) Allocator.Error!*const tir.Expr {
        try mc.c.reachExpr(kind);
        return mc.create(tir.Expr{ .type = t, .span = span, .kind = kind });
    }

    pub fn makeConstant(mc: *MethodChecker, span: ast.Span, constant: tir.Constant) Allocator.Error!*const tir.Expr {
        const t: Type = switch (constant) {
            .boolean => .boolean,
            .char => .char,
            .int => .int,
            .long => .long,
            .float => .float,
            .double => .double,
            .string => string_type,
            .null => .null,
        };
        return mc.makeExpr(span, t, .{ .constant = constant });
    }

    pub fn typeName(mc: *MethodChecker, t: Type) Allocator.Error![]const u8 {
        return mc.c.typeName(t);
    }

    const Found = union(enum) {
        local: struct { owner: *MethodChecker, local: tir.LocalId },
        field: struct { class: ClassId, field: tir.FieldId },
        class: ClassId,
        known: comptime_eval.Known,
    };

    pub fn lookupName(mc: *MethodChecker, name: []const u8) ?Found {
        var index = mc.scope.items.len;
        while (index > 0) {
            index -= 1;
            const binding = mc.scope.items[index];
            if (!std.mem.eql(u8, binding.name, name)) continue;
            if (binding.class) |id| return .{ .class = id };
            if (binding.known) |known| return .{ .known = known };
            return .{ .local = .{ .owner = mc, .local = binding.local } };
        }
        if (!mc.lambda) {
            if (mc.c.findField(mc.class, name)) |field| return .{ .field = .{ .class = mc.class, .field = field } };
        }
        if (mc.parent) |parent| return parent.lookupName(name);
        var current = mc.c.classes.items[mc.lexicalClass()].enclosing;
        while (current) |id| : (current = mc.c.classes.items[id].enclosing) {
            if (mc.c.findField(id, name)) |field| return .{ .field = .{ .class = id, .field = field } };
        }
        return null;
    }

    pub fn lexicalClass(mc: *const MethodChecker) ClassId {
        return if (mc.lambda) mc.c.classes.items[mc.class].enclosing.? else mc.class;
    }

    fn thisClass(mc: *const MethodChecker) ?ClassId {
        if (mc.lambda) return mc.c.classes.items[mc.class].closure.?.outer;
        return if (mc.static_context) null else mc.class;
    }

    fn selfExpr(mc: *MethodChecker, span: ast.Span) Error!*const tir.Expr {
        if (mc.static_context) return mc.fail(span, "non-static variable this cannot be referenced from a static context", .{});
        return mc.makeExpr(span, mc.locals.items[0].type, .{ .local = 0 });
    }

    fn thisExpr(mc: *MethodChecker, span: ast.Span) Error!*const tir.Expr {
        const class = mc.thisClass() orelse return mc.fail(span, "non-static variable this cannot be referenced from a static context", .{});
        return mc.outerThis(span, class, "variable this");
    }

    fn outerThis(mc: *MethodChecker, span: ast.Span, target: ClassId, subject: []const u8) Error!*const tir.Expr {
        return mc.enclosingInstance(span, target, subject, .inherited);
    }

    fn enclosingInstance(mc: *MethodChecker, span: ast.Span, target: ClassId, subject: []const u8, match: enum { inherited, exact }) Error!*const tir.Expr {
        if (mc.static_context) return mc.fail(span, "non-static {s} cannot be referenced from a static context", .{subject});
        var expr = try mc.makeExpr(span, mc.locals.items[0].type, .{ .local = 0 });
        var current = mc.class;
        while (if (match == .exact) mc.c.originOf(current) != mc.c.originOf(target) else !mc.c.isSubclass(current, target)) {
            const closure = mc.c.classes.items[current].closure orelse
                return mc.fail(span, "non-static {s} cannot be referenced from a static context", .{subject});
            const outer = closure.outer orelse
                return mc.fail(span, "non-static {s} cannot be referenced from a static context", .{subject});
            expr = try mc.makeExpr(span, try mc.c.thisType(outer), .{ .field = .{ .object = expr, .field = closure.outer_field.? } });
            current = outer;
        }
        return expr;
    }

    fn readVariable(mc: *MethodChecker, span: ast.Span, owner: *MethodChecker, local: tir.LocalId) Error!*const tir.Expr {
        if (owner == mc) return mc.makeExpr(span, mc.locals.items[local].type, .{ .local = local });
        var expr = try mc.makeExpr(span, mc.locals.items[0].type, .{ .local = 0 });
        var current = mc.class;
        while (mc.c.classes.items[current].closure) |closure| {
            for (closure.captures.items) |capture| {
                if (capture.owner != owner or capture.local != local) continue;
                const flags = &owner.flags.items[local];
                if (flags.captured_at == null) {
                    flags.captured_at = span;
                    flags.captured_by_lambda = closure.lambda;
                }
                return mc.makeExpr(span, mc.c.fields.items[capture.field].type, .{ .field = .{ .object = expr, .field = capture.field } });
            }
            const outer = closure.outer orelse break;
            expr = try mc.makeExpr(span, try mc.c.thisType(outer), .{ .field = .{ .object = expr, .field = closure.outer_field.? } });
            current = outer;
        }
        return mc.fail(span, "local variable {s} can't be captured here (static context)", .{owner.locals.items[local].name});
    }

    pub fn closureArguments(mc: *MethodChecker, span: ast.Span, class: ClassId, explicit_outer: ?*const tir.Expr) Error![]*const tir.Expr {
        const closure = mc.c.classes.items[class].closure orelse return &.{};
        var values: std.ArrayList(*const tir.Expr) = .empty;
        if (closure.outer) |outer| try values.append(mc.c.arena, explicit_outer orelse try mc.outerThis(span, outer, "variable this"));
        for (closure.captures.items) |capture| {
            try values.append(mc.c.arena, capture.value orelse try mc.readVariable(span, capture.owner.?, capture.local));
        }
        return values.items;
    }

    fn freeVariables(mc: *MethodChecker, span: ast.Span) Allocator.Error![]const Capture {
        const text = mc.c.classes.items[mc.lexicalClass()].source_text;
        if (span.end > text.len) return &.{};
        var found: std.ArrayList(Capture) = .empty;
        var tokens = lexer.Lexer.init(text[span.start..span.end]);
        while (true) {
            const token = tokens.next();
            if (token.tag == .eof) break;
            if (token.tag != .identifier) continue;
            const name = text[span.start + token.loc.start .. span.start + token.loc.end];
            const variable = switch (mc.lookupName(name) orelse continue) {
                .local => |variable| variable,
                .class => |id| {
                    const closure = mc.c.classes.items[id].closure orelse continue;
                    for (closure.captures.items) |capture| {
                        if (capture.owner == null) continue;
                        const duplicate = for (found.items) |existing| {
                            if (existing.owner == capture.owner and existing.local == capture.local) break true;
                        } else false;
                        if (!duplicate) try found.append(mc.c.arena, .{ .owner = capture.owner, .local = capture.local, .field = 0 });
                    }
                    continue;
                },
                else => continue,
            };
            const duplicate = for (found.items) |existing| {
                if (existing.owner == variable.owner and existing.local == variable.local) break true;
            } else false;
            if (!duplicate) try found.append(mc.c.arena, .{ .owner = variable.owner, .local = variable.local, .field = 0 });
        }
        return found.items;
    }

    fn attachClosure(mc: *MethodChecker, id: ClassId, span: ast.Span, capturing: bool, lambda: bool) Error!void {
        const c = mc.c;
        const closure = try c.arena.create(Closure);
        closure.* = .{ .lambda = lambda };
        if (capturing) {
            closure.outer = mc.thisClass();
            for (try mc.freeVariables(span)) |variable| try mc.addCapture(id, closure, variable);
            if (c.classes.items[id].superclass) |super| if (c.classes.items[super].closure) |inherited| {
                for (inherited.captures.items) |variable| {
                    const present = for (closure.captures.items) |existing| {
                        if (existing.owner == variable.owner and existing.local == variable.local) break true;
                    } else false;
                    if (!present and variable.owner != null) try mc.addCapture(id, closure, variable);
                }
            };
        }
        var checker: ?*MethodChecker = mc;
        while (checker) |current| : (checker = current.parent) {
            for (current.type_locals) |local| {
                const present = for (closure.captures.items) |existing| {
                    if (existing.owner == current and existing.local == local) break true;
                } else false;
                if (!present) try mc.addCapture(id, closure, .{ .owner = current, .local = local, .field = 0 });
            }
        }
        if (closure.outer) |outer| {
            closure.outer_field = @intCast(c.fields.items.len);
            try c.addField(id, .{ .name = "this$0", .owner = id, .type = try c.thisType(outer), .static = false, .span = span }, null, null, true);
        }
        c.classes.items[id].closure = closure;
    }

    fn addCapture(mc: *MethodChecker, id: ClassId, closure: *Closure, variable: Capture) Allocator.Error!void {
        const c = mc.c;
        const owner = variable.owner.?;
        const local = owner.locals.items[variable.local];
        const field: tir.FieldId = @intCast(c.fields.items.len);
        const name = try std.fmt.allocPrint(c.arena, "val${s}${d}", .{ local.name, closure.captures.items.len });
        try c.addField(id, .{ .name = name, .owner = id, .type = local.type, .static = false, .span = .{ .start = 0, .end = 0 } }, null, null, true);
        try closure.captures.append(c.arena, .{ .owner = owner, .local = variable.local, .field = field });
    }

    fn closureName(mc: *MethodChecker, kind: enum { anonymous, local, lambda }, name: []const u8) Allocator.Error![]const u8 {
        const lexical = &mc.c.classes.items[mc.lexicalClass()];
        switch (kind) {
            .anonymous => {
                lexical.anonymous_count += 1;
                return std.fmt.allocPrint(mc.c.arena, "{s}${d}", .{ lexical.binary_name, lexical.anonymous_count });
            },
            .lambda => {
                lexical.lambda_count += 1;
                return std.fmt.allocPrint(mc.c.arena, "{s}$$Lambda${d}", .{ lexical.binary_name, lexical.lambda_count });
            },
            .local => {
                var index: u32 = 1;
                while (true) : (index += 1) {
                    const candidate = try std.fmt.allocPrint(mc.c.arena, "{s}${d}{s}", .{ lexical.binary_name, index, name });
                    const taken = for (mc.c.classes.items) |class| {
                        if (std.mem.eql(u8, class.binary_name, candidate)) break true;
                    } else false;
                    if (!taken) return candidate;
                }
            },
        }
    }

    fn syntheticClass(mc: *MethodChecker, binary_name: []const u8, superclass: ClassId, members: []const ast.Member) Allocator.Error!ClassId {
        const c = mc.c;
        const lexical = c.classes.items[mc.lexicalClass()];
        const id: ClassId = @intCast(c.classes.items.len);
        try c.classes.append(c.arena, .{
            .name = "",
            .binary_name = binary_name,
            .package = lexical.package,
            .kind = .class,
            .abstract = false,
            .superclass = superclass,
            .enclosing = mc.lexicalClass(),
            .source_path = lexical.source_path,
            .decl = null,
            .members = members,
            .implicit = false,
            .library = false,
            .imports = lexical.imports,
            .static_imports = lexical.static_imports,
            .source_text = lexical.source_text,
            .null_marked = lexical.null_marked,
            .superset = lexical.superset,
            .local = true,
        });
        return id;
    }

    fn bindSupertypeVariables(mc: *MethodChecker, id: ClassId, super_type: Type) Allocator.Error!void {
        var vars: std.ArrayList(*const TypeVar) = .empty;
        try generics.collectVars(mc.c.arena, super_type, &vars);
        mc.c.classes.items[id].type_params = vars.items;
    }

    fn syntheticRuntime(mc: *MethodChecker, span: ast.Span, id: ClassId) Error!?tir.RuntimeType {
        if (mc.c.classes.items[id].type_params.len == 0) return null;
        return try mc.runtimeType(span, try mc.c.thisType(id));
    }

    fn checkLocalClass(mc: *MethodChecker, decl: *const ast.TypeDecl) Error!tir.Stmt {
        const c = mc.c;
        for (decl.members) |member| if (member == .type) return mc.fail(decl.name.span, "member classes inside local classes aren't supported yet", .{});
        const lexical = c.classes.items[mc.lexicalClass()];
        const id: ClassId = @intCast(c.classes.items.len);
        const source: Source = .{ .path = mc.path, .unit = undefined, .library = false, .text = lexical.source_text };
        try c.declareType(decl, source, lexical.package, mc.lexicalClass(), try mc.closureName(.local, decl.name.text));
        if (c.classes.items.len == id) return error.CheckError;
        c.classes.items[id].imports = lexical.imports;
        c.classes.items[id].static_imports = lexical.static_imports;
        c.classes.items[id].superset = lexical.superset;
        try mc.scope.append(c.arena, .{ .name = decl.name.text, .local = 0, .class = id });
        try c.resolveSupertypes(id);
        try mc.attachClosure(id, decl.span, decl.kind == .class and !decl.modifiers.flags.static, false);
        try c.declareMembers(id);
        try c.linkOverrides(id);
        try c.checkClassWithin(id, mc);
        return .{ .block = &.{} };
    }

    fn checkAnonymous(mc: *MethodChecker, span: ast.Span, new: ast.Expr.New, expected: ?Type, inferred: ?Type) Error!*const tir.Expr {
        const c = mc.c;
        if (new.outer != null) return mc.fail(span, "qualified anonymous class creation isn't supported yet", .{});
        const diamond = inferred == null and isDiamond(new.type);
        const written = inferred orelse if (diamond) try c.resolveTypeWith(mc.class, mc.type_names, new.type, .bare) else try mc.resolveType(new.type);
        if (written != .class) return mc.fail(span, "cannot instantiate {s}", .{try mc.typeName(written)});
        const super_id = written.class.id;
        const super_class = c.classes.items[super_id];
        const is_interface = super_class.kind == .interface;
        if (super_id == types.string_id) return mc.fail(span, "cannot extend final class String", .{});
        if (diamond and super_class.type_params.len == 0) return mc.fail(span, "cannot use '<>' with non-generic class {s}", .{super_class.name});
        var super_type = written;
        var super_constructor: ?Invocation = null;
        var arguments: []*const tir.Expr = &.{};
        if (is_interface) {
            if (new.arguments.len > 0) return mc.fail(span, "an anonymous class implementing an interface can't take constructor arguments", .{});
            if (diamond) {
                const target = expected orelse return mc.fail(span, "cannot infer type arguments for {s}<>", .{super_class.name});
                const specialized = try c.inferFromSupertype(super_id, target);
                if (specialized.class.id != super_id) return mc.checkAnonymous(span, new, expected, specialized);
                super_type = specialized;
            }
        } else {
            const candidates = try mc.constructorsOf(super_id);
            const checked = try mc.checkArgumentsFor(candidates, new.arguments, if (diamond) null else written, if (diamond) super_class.type_params else &.{}, null);
            const context: CallContext = if (diamond)
                .{ .diamond = super_id, .expected = expected, .pending = checked.pending, .subclassing = true }
            else
                .{ .receiver = written, .pending = checked.pending, .subclassing = true };
            const chosen = try mc.selectMethod(span, candidates, checked.arguments, context) orelse
                return mc.fail(span, "no suitable constructor found for {s}({s})", .{ super_class.name, try mc.argumentTypes(checked.arguments) });
            if (diamond) super_type = try c.genericType(super_id, chosen.class_args);
            if (super_type.class.id != super_id) return mc.checkAnonymous(span, new, expected, super_type);
            super_constructor = chosen;
            arguments = try mc.passArguments(span, checked.arguments, chosen);
        }
        const id = try mc.syntheticClass(try mc.closureName(.anonymous, ""), if (is_interface) types.object_id else super_id, new.body.?);
        if (is_interface) {
            try c.classes.items[id].interfaces.append(c.arena, super_id);
            try c.classes.items[id].interface_types.append(c.arena, super_type);
        } else c.classes.items[id].super_type = super_type;
        try mc.bindSupertypeVariables(id, super_type);
        try mc.attachClosure(id, span, true, false);
        try c.declareMembers(id);
        try c.linkOverrides(id);
        const constructor_id = for (c.classes.items[id].methods.items) |method_id| {
            if (c.methods.items[method_id].kind == .constructor) break method_id;
        } else unreachable;
        c.method_decls.items[constructor_id] = .none;
        const passed_types = try c.arena.alloc(Type, arguments.len);
        for (arguments, passed_types) |argument, *slot| slot.* = argument.type;
        c.methods.items[constructor_id].params = passed_types;
        try c.checkClassWithin(id, mc);
        try mc.checkAnonymousConstructor(span, id, constructor_id, super_id, super_constructor);
        const hidden = try mc.closureArguments(span, id, null);
        return mc.makeExpr(span, super_type, .{ .new_object = .{
            .class = id,
            .constructor = constructor_id,
            .arguments = try std.mem.concat(c.arena, *const tir.Expr, &.{ hidden, arguments }),
            .runtime = try mc.syntheticRuntime(span, id),
        } });
    }

    fn checkAnonymousConstructor(mc: *MethodChecker, span: ast.Span, id: ClassId, constructor_id: tir.MethodId, super_id: ClassId, super_constructor: ?Invocation) Error!void {
        const c = mc.c;
        const method = c.methods.items[constructor_id];
        var cm = try MethodChecker.start(c, id, mc.path, method, mc);
        const saved = c.type_scope;
        c.type_scope = &cm;
        defer c.type_scope = saved;
        try cm.declareHiddenParams();
        const first_param = cm.locals.items.len;
        for (method.params) |param| _ = try cm.hiddenLocal(param);
        cm.param_count = @intCast(cm.locals.items.len);
        var statements: std.ArrayList(tir.Stmt) = .empty;
        try cm.closureFieldAssignments(span, &statements);
        if (super_constructor) |chosen| if (super_id != types.object_id) {
            var arguments: std.ArrayList(*const tir.Expr) = .empty;
            try arguments.appendSlice(c.arena, try cm.closureArguments(span, super_id, null));
            for (method.params, first_param..) |param, local| {
                try arguments.append(c.arena, try cm.makeExpr(span, param, .{ .local = @intCast(local) }));
            }
            try statements.append(c.arena, .{ .expr = try cm.makeExpr(span, .void, .{ .call = .{
                .method = chosen.method,
                .dispatch = .special,
                .receiver = try cm.selfExpr(span),
                .arguments = arguments.items,
            } }) });
        };
        try cm.appendInstanceInitializers(&statements);
        c.methods.items[constructor_id].body = .{ .code = try cm.finish(statements.items) };
    }

    const Functional = struct {
        method: tir.MethodId,
        params: []const Type,
        return_type: Type,
        interface_type: Type,
    };

    fn functionalMethod(mc: *MethodChecker, target: Type) Allocator.Error!?Functional {
        const c = mc.c;
        if (target != .class or c.classes.items[target.class.id].kind != .interface) return null;
        const ground = try mc.groundType(target);
        const interfaces = try std.mem.concat(c.arena, ClassId, &.{ &.{target.class.id}, try c.ancestorsOf(target.class.id) });
        var found: ?tir.MethodId = null;
        for (interfaces) |iface| {
            if (c.classes.items[iface].kind != .interface) continue;
            for (c.classes.items[iface].methods.items) |method_id| {
                const method = c.methods.items[method_id];
                if (!method.abstract or method.kind != .instance or isObjectMethod(method) or c.method_fixed_vars.contains(method_id)) continue;
                if (mc.overriddenByDefault(interfaces, method_id)) continue;
                if (found) |existing| {
                    const same = std.mem.indexOfScalar(tir.MethodId, c.methods.items[existing].overrides, method_id) != null or
                        (std.mem.eql(u8, method.name, c.methods.items[existing].name) and sameTypes(method.params, c.methods.items[existing].params));
                    if (!same) return null;
                } else found = method_id;
            }
        }
        const method_id = found orelse return null;
        const method = c.methods.items[method_id];
        const frame = try c.memberSubstitution(ground, method.owner);
        return .{
            .method = method_id,
            .params = try c.substituteAll(method.params, frame),
            .return_type = try c.substitute(method.return_type, frame),
            .interface_type = ground,
        };
    }

    fn overriddenByDefault(mc: *MethodChecker, interfaces: []const ClassId, method_id: tir.MethodId) bool {
        for (interfaces) |iface| {
            for (mc.c.classes.items[iface].methods.items) |candidate_id| {
                const candidate = mc.c.methods.items[candidate_id];
                if (!candidate.abstract and std.mem.indexOfScalar(tir.MethodId, candidate.overrides, method_id) != null) return true;
            }
        }
        return false;
    }

    fn groundType(mc: *MethodChecker, target: Type) Allocator.Error!Type {
        const class = target.class;
        const vars = mc.c.classes.items[class.id].type_params;
        if (class.args.len == 0) return target;
        const args = try mc.c.arena.alloc(Type, class.args.len);
        for (class.args, args, 0..) |arg, *slot, index| {
            slot.* = if (arg != .wildcard) arg else switch (arg.wildcard.kind) {
                .extends, .super => arg.wildcard.bound,
                .unbounded => if (index < vars.len and vars[index].bounds.len > 0) try mc.c.erasure(vars[index].bounds[0]) else object_type,
            };
        }
        return .{ .class = .{ .id = class.id, .args = args } };
    }

    fn checkFunctional(mc: *MethodChecker, value: *const ast.Expr, target: Type, probe: ?*std.ArrayList(Type)) Error!*const tir.Expr {
        return switch (value.kind) {
            .lambda => |lambda| mc.checkLambda(value.span, lambda, target, probe),
            .method_ref => |reference| mc.checkMethodRef(value.span, reference, target, probe),
            else => unreachable,
        };
    }

    fn functionalClass(mc: *MethodChecker, span: ast.Span, functional: Functional, capturing: bool) Error!struct { ClassId, tir.MethodId } {
        const c = mc.c;
        const id = try mc.syntheticClass(try mc.closureName(.lambda, ""), types.object_id, &.{});
        var root = mc;
        while (root.lambda) root = root.parent orelse break;
        c.classes.items[id].lambda = .{
            .outer = root.class,
            .method = if (std.mem.eql(u8, root.method_name, "<init>")) "new" else if (std.mem.eql(u8, root.method_name, "<clinit>")) "static" else root.method_name,
            .offset = span.start,
            .reference = !capturing,
        };
        try c.classes.items[id].interfaces.append(c.arena, functional.interface_type.class.id);
        try c.classes.items[id].interface_types.append(c.arena, functional.interface_type);
        try mc.bindSupertypeVariables(id, functional.interface_type);
        try mc.attachClosure(id, span, capturing, true);
        const method_id: tir.MethodId = @intCast(c.methods.items.len);
        try c.addMethod(id, .{
            .name = c.methods.items[functional.method].name,
            .owner = id,
            .kind = .instance,
            .abstract = false,
            .private = false,
            .params = functional.params,
            .return_type = functional.return_type,
            .body = .unchecked,
            .span = span,
        }, .none);
        try c.declareMembers(id);
        try c.linkOverrides(id);
        return .{ id, method_id };
    }

    fn instantiateFunctional(mc: *MethodChecker, span: ast.Span, id: ClassId, functional: Functional) Error!*const tir.Expr {
        const c = mc.c;
        const constructor_id = for (c.classes.items[id].methods.items) |method_id| {
            if (c.methods.items[method_id].kind == .constructor) break method_id;
        } else unreachable;
        try c.checkMethodWithin(constructor_id, mc);
        return mc.makeExpr(span, functional.interface_type, .{ .new_object = .{
            .class = id,
            .constructor = constructor_id,
            .arguments = try mc.closureArguments(span, id, null),
            .runtime = try mc.syntheticRuntime(span, id),
        } });
    }

    fn checkLambda(mc: *MethodChecker, span: ast.Span, lambda: ast.Expr.Lambda, target: Type, probe: ?*std.ArrayList(Type)) Error!*const tir.Expr {
        const c = mc.c;
        const functional = try mc.functionalMethod(target) orelse
            return mc.fail(span, "incompatible types: {s} is not a functional interface", .{try mc.typeName(target)});
        const param_count = switch (lambda.params) {
            .inferred => |names| names.len,
            .typed => |params| params.len,
        };
        if (param_count != functional.params.len) return mc.fail(span, "incompatible parameter count in lambda expression: expected {d}, found {d}", .{ functional.params.len, param_count });
        const id, const method_id = try mc.functionalClass(span, functional, true);
        var lm = try MethodChecker.start(c, id, mc.path, c.methods.items[method_id], mc);
        lm.lambda = true;
        lm.inferred_returns = probe;
        const saved = c.type_scope;
        c.type_scope = &lm;
        defer c.type_scope = saved;
        switch (lambda.params) {
            .inferred => |names| for (names, functional.params) |name, param| {
                _ = try lm.declareLocal(name.text, param);
            },
            .typed => |params| for (params, functional.params) |param, expected| {
                const declared = if (try isVar(c, mc.class, param.type)) expected else try lm.resolveType(param.type);
                if (!declared.eql(expected)) return mc.fail(param.name.span, "incompatible parameter types in lambda expression: expected {s}, found {s}", .{ try mc.typeName(expected), try mc.typeName(declared) });
                _ = try lm.declareLocal(param.name.text, declared);
            },
        }
        lm.param_count = @intCast(lm.locals.items.len);
        const statements: []const tir.Stmt = switch (lambda.body) {
            .block => |block| try lm.checkStatements(block.statements),
            .expr => |body| blk: {
                if (functional.return_type == .void) break :blk try c.arena.dupe(tir.Stmt, &.{.{ .expr = try lm.checkExpression(body) }});
                if (probe) |returns| {
                    const value = try lm.checkExpression(body);
                    try returns.append(c.arena, value.type);
                    break :blk try c.arena.dupe(tir.Stmt, &.{.{ .@"return" = value }});
                }
                const value = try lm.coerce(try lm.checkInitializer(body, functional.return_type), functional.return_type);
                break :blk try c.arena.dupe(tir.Stmt, &.{.{ .@"return" = value }});
            },
        };
        c.methods.items[method_id].body = .{ .code = try lm.finish(statements) };
        return mc.instantiateFunctional(span, id, functional);
    }

    fn checkMethodRef(mc: *MethodChecker, span: ast.Span, reference: ast.Expr.MethodRef, target: Type, probe: ?*std.ArrayList(Type)) Error!*const tir.Expr {
        const c = mc.c;
        const functional = try mc.functionalMethod(target) orelse
            return mc.fail(span, "incompatible types: {s} is not a functional interface", .{try mc.typeName(target)});
        var bound: ?*const tir.Expr = null;
        var target_type: ?Type = null;
        switch (reference.target) {
            .type => |syntax| target_type = try mc.c.resolveTypeWith(mc.class, mc.type_names, syntax, .wildcards),
            .expr => |expr| switch (expr.kind) {
                .super => return mc.fail(span, "super method references aren't supported yet", .{}),
                else => switch (try mc.checkOperand(expr)) {
                    .class => |id| target_type = try c.resolveTypeWith(id, &.{}, .{ .span = expr.span, .kind = .{ .named = try c.arena.dupe(ast.Type.Segment, &.{.{ .name = .{ .text = c.classes.items[id].name, .span = expr.span }, .arguments = null }}) } }, .wildcards),
                    .package => |name| return mc.fail(expr.span, "cannot find symbol: {s}", .{name}),
                    .known => return mc.fail(expr.span, "method references to comptime values aren't supported", .{}),
                    .value => |value| bound = value,
                },
            },
        }
        const id, const method_id = try mc.functionalClass(span, functional, false);
        if (bound) |receiver| {
            const closure = c.classes.items[id].closure.?;
            const field: tir.FieldId = @intCast(c.fields.items.len);
            try c.addField(id, .{ .name = "receiver$", .owner = id, .type = receiver.type, .static = false, .span = span }, null, null, true);
            try closure.captures.append(c.arena, .{ .owner = null, .local = 0, .field = field, .value = receiver });
        }
        var rm = try MethodChecker.start(c, id, mc.path, c.methods.items[method_id], mc);
        rm.lambda = true;
        rm.inferred_returns = probe;
        const saved = c.type_scope;
        c.type_scope = &rm;
        defer c.type_scope = saved;
        const params = try c.arena.alloc(*const tir.Expr, functional.params.len);
        for (functional.params, params) |param, *slot| {
            const local = try rm.hiddenLocal(param);
            slot.* = try rm.makeExpr(span, param, .{ .local = local });
        }
        rm.param_count = @intCast(rm.locals.items.len);
        const receiver: ?*const tir.Expr = if (bound) |value| blk: {
            const closure = c.classes.items[id].closure.?;
            const self = try rm.makeExpr(span, rm.locals.items[0].type, .{ .local = 0 });
            break :blk try rm.makeExpr(span, value.type, .{ .field = .{ .object = self, .field = closure.captures.items[0].field } });
        } else null;
        const result = try rm.referencedCall(span, reference, target_type, receiver, params);
        const statement: tir.Stmt = if (functional.return_type == .void) .{ .expr = result } else blk: {
            if (probe) |returns| {
                try returns.append(c.arena, result.type);
                break :blk .{ .@"return" = result };
            }
            break :blk .{ .@"return" = try rm.coerce(result, functional.return_type) };
        };
        c.methods.items[method_id].body = .{ .code = try rm.finish(try c.arena.dupe(tir.Stmt, &.{statement})) };
        return mc.instantiateFunctional(span, id, functional);
    }

    fn referencedCall(rm: *MethodChecker, span: ast.Span, reference: ast.Expr.MethodRef, target_type: ?Type, receiver: ?*const tir.Expr, params: []*const tir.Expr) Error!*const tir.Expr {
        const c = rm.c;
        const name = reference.name.text;
        const explicit = try rm.resolveTypeArguments(reference.type_arguments);
        if (std.mem.eql(u8, name, "new")) {
            const created = target_type.?;
            if (created == .array) {
                if (params.len != 1) return rm.fail(span, "array constructor references take one int argument", .{});
                return rm.makeExpr(span, created, .{ .new_array = .{ .lengths = try c.arena.dupe(*const tir.Expr, &.{try rm.convertIndex(params[0])}) } });
            }
            if (created != .class) return rm.fail(span, "cannot instantiate {s}", .{try rm.typeName(created)});
            return rm.referencedCreation(span, created, params);
        }
        if (receiver) |object| {
            const class = try c.receiverClass(object.type) orelse return rm.fail(span, "cannot call methods on {s}", .{try rm.typeName(object.type)});
            return rm.invoke(span, class, object, object.type, name, params, explicit, false);
        }
        const class_type = target_type.?;
        const class = try c.receiverClass(class_type) orelse return rm.fail(span, "cannot call methods on {s}", .{try rm.typeName(class_type)});
        const candidates = try rm.collectMethods(class, name);
        var statics: std.ArrayList(tir.MethodId) = .empty;
        var instances: std.ArrayList(tir.MethodId) = .empty;
        for (candidates) |method_id| {
            try (if (c.methods.items[method_id].kind == .static) &statics else &instances).append(c.arena, method_id);
        }
        const as_static = try rm.selectMethod(span, statics.items, params, .{ .explicit = explicit });
        const as_unbound = if (params.len > 0 and try c.isSubtype(params[0].type, try c.erasure(class_type)))
            try rm.selectMethod(span, instances.items, params[1..], .{ .receiver = params[0].type, .explicit = explicit })
        else
            null;
        if (as_static != null and as_unbound != null) return rm.fail(span, "reference to {s} is ambiguous", .{name});
        if (as_static) |chosen| return rm.finishCall(span, chosen, null, params, false);
        if (as_unbound) |chosen| return rm.finishCall(span, chosen, params[0], params[1..], false);
        return rm.fail(span, "invalid method reference: no suitable method {s} found in {s}", .{ name, try rm.typeName(class_type) });
    }

    fn referencedCreation(rm: *MethodChecker, span: ast.Span, created: Type, params: []*const tir.Expr) Error!*const tir.Expr {
        const c = rm.c;
        const class_id = created.class.id;
        const diamond = c.classes.items[class_id].type_params.len > 0 and created.class.args.len > 0 and created.class.args[0] == .wildcard;
        const expected: ?Type = if (rm.inferred_returns == null and rm.return_type.isReference()) rm.return_type else null;
        const context: CallContext = if (diamond) .{ .diamond = class_id, .expected = expected } else .{ .receiver = created };
        const chosen = try rm.selectMethod(span, try rm.constructorsOf(class_id), params, context) orelse
            return rm.fail(span, "no suitable constructor found for {s}({s})", .{ c.classes.items[class_id].name, try rm.argumentTypes(params) });
        if (diamond and anyPrimitive(chosen.class_args)) return rm.referencedCreation(span, try c.genericType(class_id, chosen.class_args), params);
        const passed = try rm.passArguments(span, params, chosen);
        const created_type: Type = if (diamond) .{ .class = .{ .id = class_id, .args = chosen.class_args } } else created;
        const hidden = try rm.closureArguments(span, class_id, null);
        return rm.makeExpr(span, created_type, .{ .new_object = .{
            .class = class_id,
            .constructor = chosen.method,
            .arguments = try std.mem.concat(c.arena, *const tir.Expr, &.{ hidden, passed }),
            .runtime = if (c.classes.items[class_id].type_params.len > 0) try rm.runtimeType(span, created_type) else null,
        } });
    }

    fn invoke(rm: *MethodChecker, span: ast.Span, class: ClassId, object: *const tir.Expr, receiver_type: Type, name: []const u8, arguments: []*const tir.Expr, explicit: []const Type, super_call: bool) Error!*const tir.Expr {
        const candidates = try rm.collectMethods(class, name);
        const chosen = try rm.selectMethod(span, candidates, arguments, .{ .receiver = receiver_type, .explicit = explicit }) orelse
            return rm.fail(span, "invalid method reference: no suitable method {s}({s})", .{ name, try rm.argumentTypes(arguments) });
        return rm.finishCall(span, chosen, object, arguments, super_call);
    }

    fn finishCall(mc: *MethodChecker, span: ast.Span, chosen: Invocation, receiver: ?*const tir.Expr, arguments: []*const tir.Expr, super_call: bool) Error!*const tir.Expr {
        const method = mc.c.methods.items[chosen.method];
        if (method.kind != .static and receiver == null) return mc.fail(span, "non-static method {s} cannot be referenced from a static context", .{method.name});
        const passed = try mc.passArguments(span, arguments, chosen);
        const dispatch: tir.Dispatch = if (method.kind == .static)
            .static
        else if (super_call or method.private)
            .special
        else if (mc.c.classes.items[method.owner].kind == .interface)
            .interface
        else
            .virtual;
        return mc.makeExpr(span, chosen.return_type, .{ .call = .{
            .method = chosen.method,
            .dispatch = dispatch,
            .receiver = if (method.kind == .static) null else receiver,
            .arguments = passed,
            .type_arguments = try mc.runtimeTypes(span, chosen.type_args),
        } });
    }

    pub fn declareLocal(mc: *MethodChecker, name: []const u8, t: Type) Allocator.Error!tir.LocalId {
        const id: tir.LocalId = @intCast(mc.locals.items.len);
        try mc.locals.append(mc.c.arena, .{ .name = name, .type = t });
        try mc.flags.append(mc.c.arena, .{});
        try mc.scope.append(mc.c.arena, .{ .name = name, .local = id });
        return id;
    }

    fn hiddenLocal(mc: *MethodChecker, t: Type) Allocator.Error!tir.LocalId {
        const id: tir.LocalId = @intCast(mc.locals.items.len);
        try mc.locals.append(mc.c.arena, .{ .name = "$hidden", .type = t });
        try mc.flags.append(mc.c.arena, .{});
        return id;
    }

    pub fn newTarget(mc: *MethodChecker) tir.TargetId {
        defer mc.target_count += 1;
        return mc.target_count;
    }

    pub fn checkStatements(mc: *MethodChecker, statements: []const ast.Stmt) Allocator.Error![]const tir.Stmt {
        const scope_mark = mc.scope.items.len;
        defer mc.scope.shrinkRetainingCapacity(scope_mark);
        const type_names = mc.type_names;
        defer mc.type_names = type_names;
        return mc.checkStatementsInScope(statements);
    }

    fn checkStatementsInScope(mc: *MethodChecker, statements: []const ast.Stmt) Allocator.Error![]const tir.Stmt {
        var checked: std.ArrayList(tir.Stmt) = .empty;
        for (statements) |*statement| {
            if (mc.checkStatement(statement)) |result| {
                try checked.append(mc.c.arena, result);
                if (statement.kind == .@"comptime" and comptime_eval.endsHere(result)) break;
            } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.CheckError => {},
            }
        }
        return checked.items;
    }

    pub fn checkNestedStatement(mc: *MethodChecker, statement: *const ast.Stmt) Error!*const tir.Stmt {
        const scope_mark = mc.scope.items.len;
        defer mc.scope.shrinkRetainingCapacity(scope_mark);
        return mc.create(try mc.checkStatement(statement));
    }

    fn checkStatement(mc: *MethodChecker, statement: *const ast.Stmt) Error!tir.Stmt {
        switch (statement.kind) {
            .block => |block| return .{ .block = try mc.checkStatements(block.statements) },
            .local => |local| return .{ .block = if (local.modifiers.flags.@"comptime") try mc.declareConstants(local) else try mc.checkLocal(local) },
            .@"comptime" => |inner| return comptime_eval.checkStatement(mc, inner),
            .expr => |value| {
                if (value.kind == .constructor_call) return mc.fail(value.span, "call to {s}() must be the first statement in a constructor", .{@tagName(value.kind.constructor_call.kind)});
                return .{ .expr = try mc.checkExpression(value) };
            },
            .@"if" => |branch| {
                const condition = try mc.checkCondition(branch.condition);
                if (mc.knownInSpecialization(condition)) |known| {
                    if (known) return (try mc.checkNestedStatement(branch.then)).*;
                    return if (branch.otherwise) |otherwise| (try mc.checkNestedStatement(otherwise)).* else .{ .block = &.{} };
                }
                if (mc.c.specialization != null) if (try mc.branchAfterEffect(condition, branch)) |taken| return taken;
                return .{ .@"if" = .{
                    .condition = condition,
                    .then = try mc.checkNestedStatement(branch.then),
                    .otherwise = if (branch.otherwise) |otherwise| try mc.checkNestedStatement(otherwise) else null,
                } };
            },
            .@"while", .do_while, .@"for", .for_each => return mc.checkLoop(statement, null),
            .labeled => |labeled| return mc.checkLabeled(labeled),
            .@"break" => |label| return .{ .@"break" = try mc.findJump(statement.span, label, .@"break") },
            .@"continue" => |label| {
                const target = try mc.findJump(statement.span, label, .@"continue");
                for (mc.jumps.items) |jump| if (jump.target == target) if (jump.unrolled_next) |next| return .{ .@"break" = next };
                return .{ .@"continue" = target };
            },
            .@"return" => |value| return .{ .@"return" = try mc.checkReturn(statement.span, value) },
            .throw => |value| {
                const thrown = try mc.checkExpression(value);
                if (!try mc.isThrowable(thrown.type)) return mc.fail(value.span, "incompatible types: {s} cannot be converted to Throwable", .{try mc.typeName(thrown.type)});
                return .{ .throw = thrown };
            },
            .@"try" => |try_statement| return mc.checkTry(try_statement),
            .@"switch" => |switch_statement| return .{ .@"switch" = (try mc.checkSwitch(statement.span, switch_statement, false, null)).* },
            .yield => |value| return mc.checkYield(statement.span, value),
            .empty, .assert => return .{ .block = &.{} },
            .invalid => return error.CheckError,
            .synchronized => |sync| {
                const lock = try mc.checkExpression(sync.lock);
                if (lock.type.isPrimitive() or lock.type == .null) {
                    return mc.fail(sync.lock.span, "synchronized needs an object to lock, not {s}", .{try mc.typeName(lock.type)});
                }
                return .{ .block = try mc.synchronize(statement.span, lock, try mc.checkStatements(sync.body.statements)) };
            },
            .local_type => |decl| return mc.checkLocalClass(decl),
        }
    }

    fn isThrowable(mc: *MethodChecker, t: Type) Allocator.Error!bool {
        const throwable = try mc.c.findClassByQualifiedName("java.lang.Throwable") orelse return false;
        return t == .null or try mc.c.isSubtype(t, Type.of(throwable));
    }

    fn checkLocal(mc: *MethodChecker, local: ast.Local) Error![]const tir.Stmt {
        const inferred = try isVar(mc.c, mc.class, local.type);
        const base: ?Type = if (inferred) null else try mc.resolveDeclared(local.modifiers, local.type);
        var inits: std.ArrayList(tir.Stmt) = .empty;
        for (local.declarators) |declarator| {
            const declared: ?Type = if (base) |known| try mc.c.arrayOf(known, declarator.dims) else null;
            const value: ?*const tir.Expr = if (declarator.init) |init| mc.checkInitializer(init, declared) catch |err| {
                if (declared) |known| _ = try mc.declareLocal(declarator.name.text, known);
                return err;
            } else null;
            const local_type = declared orelse blk: {
                const initial = value orelse return mc.fail(declarator.name.span, "'var' needs an initializer", .{});
                if (initial.type == .null or initial.type == .void) {
                    return mc.fail(declarator.name.span, "cannot infer a type for '{s}'", .{declarator.name.text});
                }
                break :blk initial.type;
            };
            const converted: ?*const tir.Expr = if (value) |initial| mc.coerce(initial, local_type) catch |err| {
                _ = try mc.declareLocal(declarator.name.text, local_type);
                return err;
            } else null;
            const id = try mc.declareLocal(declarator.name.text, local_type);
            mc.flags.items[id].initialized = converted != null;
            try inits.append(mc.c.arena, .{ .local = .{ .local = id, .value = converted } });
        }
        return inits.items;
    }

    pub fn declareConstants(mc: *MethodChecker, local: ast.Local) Error![]const tir.Stmt {
        const inferred = try isVar(mc.c, mc.class, local.type);
        const base: ?Type = if (inferred) null else try mc.resolveDeclared(local.modifiers, local.type);
        for (local.declarators) |declarator| {
            try comptime_eval.requireSuperset(mc, declarator.name.span);
            const init = declarator.init orelse return mc.fail(declarator.name.span, "a comptime variable needs a value", .{});
            const known: comptime_eval.Known = if (inferred) if (try comptime_eval.evaluate(mc, init)) |operand| switch (operand) {
                .known => |known| known,
                else => .{ .constant = try comptime_eval.requireConstant(mc, operand.value) },
            } else .{ .constant = try comptime_eval.requireConstant(mc, try mc.checkExpression(init)) } else blk: {
                const value = try mc.coerce(try mc.checkInitializer(init, base), base.?);
                break :blk .{ .constant = try comptime_eval.requireConstant(mc, value) };
            };
            if (known == .type) try comptime_eval.nameType(mc, declarator.name.text, known.type) else {
                try mc.scope.append(mc.c.arena, .{ .name = declarator.name.text, .local = 0, .known = known });
            }
        }
        return &.{};
    }

    fn checkInitializer(mc: *MethodChecker, init: *const ast.Expr, expected: ?Type) Error!*const tir.Expr {
        if (init.kind == .array_initializer) {
            const target = expected orelse return mc.fail(init.span, "array initializer needs an explicit target type", .{});
            return mc.checkArrayLiteral(init.span, target, init.kind.array_initializer);
        }
        return mc.checkExpecting(init, expected);
    }

    fn checkArrayLiteral(mc: *MethodChecker, span: ast.Span, target: Type, elements: []const *const ast.Expr) Error!*const tir.Expr {
        if (target != .array) return mc.fail(span, "illegal initializer for {s}", .{try mc.typeName(target)});
        const element_type = target.array.*;
        const checked = try mc.c.arena.alloc(*const tir.Expr, elements.len);
        for (elements, checked) |element, *slot| {
            slot.* = try mc.coerce(try mc.checkInitializer(element, element_type), element_type);
        }
        return mc.makeExpr(span, target, .{ .array_literal = checked });
    }

    pub fn checkCondition(mc: *MethodChecker, condition: *const ast.Expr) Error!*const tir.Expr {
        const value = try mc.unboxed(try mc.checkExpression(condition));
        if (value.type != .boolean) {
            return mc.fail(condition.span, "incompatible types: {s} cannot be converted to boolean", .{try mc.typeName(value.type)});
        }
        return value;
    }

    fn checkLabeled(mc: *MethodChecker, labeled: ast.Labeled) Error!tir.Stmt {
        switch (labeled.body.kind) {
            .@"while", .do_while, .@"for", .for_each => return mc.checkLoop(labeled.body, labeled.label.text),
            else => {},
        }
        const target = mc.newTarget();
        try mc.jumps.append(mc.c.arena, .{ .label = labeled.label.text, .target = target, .kind = .label });
        defer _ = mc.jumps.pop();
        return .{ .labeled = .{ .target = target, .body = try mc.checkNestedStatement(labeled.body) } };
    }

    fn checkLoop(mc: *MethodChecker, statement: *const ast.Stmt, label: ?[]const u8) Error!tir.Stmt {
        const scope_mark = mc.scope.items.len;
        defer mc.scope.shrinkRetainingCapacity(scope_mark);
        const target = mc.newTarget();
        try mc.jumps.append(mc.c.arena, .{ .label = label, .target = target, .kind = .loop });
        defer _ = mc.jumps.pop();
        switch (statement.kind) {
            .@"while", .do_while => |loop| {
                const condition = try mc.checkCondition(loop.condition);
                return .{ .loop = .{
                    .target = target,
                    .test_first = statement.kind == .@"while",
                    .init = &.{},
                    .condition = condition,
                    .update = &.{},
                    .body = try mc.checkNestedStatement(loop.body),
                } };
            },
            .@"for" => |loop| {
                var init: std.ArrayList(tir.Stmt) = .empty;
                for (loop.init) |*statement_init| try init.append(mc.c.arena, try mc.checkStatement(statement_init));
                const condition: ?*const tir.Expr = if (loop.condition) |condition| try mc.checkCondition(condition) else null;
                var update: std.ArrayList(*const tir.Expr) = .empty;
                for (loop.update) |value| try update.append(mc.c.arena, try mc.checkExpression(value));
                return .{ .loop = .{
                    .target = target,
                    .test_first = true,
                    .init = init.items,
                    .condition = condition,
                    .update = update.items,
                    .body = try mc.checkNestedStatement(loop.body),
                } };
            },
            .for_each => |loop| return mc.checkForEach(statement.span, target, loop),
            else => unreachable,
        }
    }

    fn checkForEach(mc: *MethodChecker, span: ast.Span, target: tir.TargetId, loop: ast.ForEach) Error!tir.Stmt {
        const iterable = try mc.checkExpression(loop.iterable);
        if (iterable.type != .array) return mc.checkForEachIterable(span, target, loop, iterable);
        const element_type = iterable.type.array.*;
        const array_local = try mc.hiddenLocal(iterable.type);
        const index_local = try mc.hiddenLocal(.int);
        const array_ref = try mc.makeExpr(span, iterable.type, .{ .local = array_local });
        const index_ref = try mc.makeExpr(span, .int, .{ .local = index_local });
        const length = try mc.makeExpr(span, .int, .{ .array_length = array_ref });
        const condition = try mc.makeExpr(span, .boolean, .{ .binary = .{ .op = .less, .operand_type = .int, .lhs = index_ref, .rhs = length } });
        const update = try mc.makeExpr(span, .int, .{ .increment = .{ .target = .{ .local = index_local }, .delta = 1, .prefix = true } });
        const declared = if (try isVar(mc.c, mc.class, loop.type)) element_type else try mc.resolveType(loop.type);
        const element = try mc.makeExpr(span, element_type, .{ .index = .{ .array = array_ref, .index = index_ref } });
        const variable = try mc.declareLocal(loop.name.text, declared);
        const assigned = try mc.coerce(element, declared);
        const body = try mc.checkNestedStatement(loop.body);
        const inner = try mc.c.arena.dupe(tir.Stmt, &.{ .{ .local = .{ .local = variable, .value = assigned } }, body.* });
        const init = try mc.c.arena.dupe(tir.Stmt, &.{
            .{ .local = .{ .local = array_local, .value = iterable } },
            .{ .local = .{ .local = index_local, .value = try mc.makeConstant(span, .{ .int = 0 }) } },
        });
        return .{ .loop = .{
            .target = target,
            .test_first = true,
            .init = init,
            .condition = condition,
            .update = try mc.c.arena.dupe(*const tir.Expr, &.{update}),
            .body = try mc.create(tir.Stmt{ .block = inner }),
        } };
    }

    fn checkForEachIterable(mc: *MethodChecker, span: ast.Span, target: tir.TargetId, loop: ast.ForEach, iterable: *const tir.Expr) Error!tir.Stmt {
        const c = mc.c;
        const iterable_id = try c.findClassByQualifiedName("java.lang.Iterable") orelse return mc.fail(span, "java.lang.Iterable is missing from the class library", .{});
        const view = try c.asGeneric(iterable.type, iterable_id) orelse
            return mc.fail(loop.iterable.span, "for-each not applicable to expression type {s}", .{try mc.typeName(iterable.type)});
        const iterator_method = c.findMethod(view.id, "iterator", &.{}).?;
        const s: Substitution = .{ .vars = c.classes.items[view.id].type_params, .args = view.args };
        const iterator_type = try c.substitute(c.methods.items[iterator_method].return_type, s);
        const iterator_id = iterator_type.class.id;
        const element_type = generics.upperBound((try c.expandArgs(view))[0]);
        const iterator_local = try mc.hiddenLocal(iterator_type);
        const iterator_ref = try mc.makeExpr(span, iterator_type, .{ .local = iterator_local });
        const start_iteration = try mc.makeExpr(span, iterator_type, .{ .call = .{ .method = iterator_method, .dispatch = .interface, .receiver = iterable, .arguments = &.{} } });
        const condition = try mc.makeExpr(span, .boolean, .{ .call = .{ .method = c.findMethod(iterator_id, "hasNext", &.{}).?, .dispatch = .interface, .receiver = iterator_ref, .arguments = &.{} } });
        const element = try mc.makeExpr(span, element_type, .{ .call = .{ .method = c.findMethod(iterator_id, "next", &.{}).?, .dispatch = .interface, .receiver = iterator_ref, .arguments = &.{} } });
        const declared = if (try isVar(c, mc.class, loop.type)) element_type else try mc.resolveType(loop.type);
        const variable = try mc.declareLocal(loop.name.text, declared);
        const assigned = try mc.coerce(element, declared);
        const body = try mc.checkNestedStatement(loop.body);
        const inner = try c.arena.dupe(tir.Stmt, &.{ .{ .local = .{ .local = variable, .value = assigned } }, body.* });
        return .{ .loop = .{
            .target = target,
            .test_first = true,
            .init = try c.arena.dupe(tir.Stmt, &.{.{ .local = .{ .local = iterator_local, .value = start_iteration } }}),
            .condition = condition,
            .update = &.{},
            .body = try mc.create(tir.Stmt{ .block = inner }),
        } };
    }

    const JumpUse = enum { @"break", @"continue" };

    fn findJump(mc: *MethodChecker, span: ast.Span, label: ?ast.Name, use: JumpUse) Error!tir.TargetId {
        var index = mc.jumps.items.len;
        while (index > 0) {
            index -= 1;
            const jump = mc.jumps.items[index];
            if (jump.kind == .switch_expression) return mc.fail(span, "{s} out of switch expression", .{@tagName(use)});
            if (label) |wanted| {
                if (jump.label == null or !std.mem.eql(u8, jump.label.?, wanted.text)) continue;
                if (use == .@"continue" and jump.kind != .loop) return mc.fail(span, "not a loop label: {s}", .{wanted.text});
                return jump.target;
            }
            if (jump.kind == .loop or (use == .@"break" and jump.kind == .switch_statement)) return jump.target;
        }
        if (label) |wanted| return mc.fail(span, "undefined label: {s}", .{wanted.text});
        return mc.fail(span, "{s} outside of loop", .{@tagName(use)});
    }

    fn checkReturn(mc: *MethodChecker, span: ast.Span, value: ?*const ast.Expr) Error!?*const tir.Expr {
        for (mc.jumps.items) |jump| if (jump.kind == .switch_expression) return mc.fail(span, "return outside of enclosing switch expression", .{});
        const returned = value orelse {
            if (mc.return_type != .void) return mc.fail(span, "missing return value", .{});
            return null;
        };
        if (mc.return_type == .void) return mc.fail(returned.span, "unexpected return value", .{});
        if (mc.inferred_returns) |returns| {
            const checked = try mc.checkExpression(returned);
            try returns.append(mc.c.arena, checked.type);
            return checked;
        }
        return try mc.coerce(try mc.checkInitializer(returned, mc.return_type), mc.return_type);
    }

    fn checkTry(mc: *MethodChecker, try_statement: ast.Try) Error!tir.Stmt {
        const resource_mark = mc.scope.items.len;
        const body = if (try_statement.resources.len > 0) try mc.withResources(try_statement.resources, try_statement.body) else try mc.checkStatements(try_statement.body.statements);
        mc.scope.shrinkRetainingCapacity(resource_mark);
        if (try_statement.resources.len > 0 and try_statement.catches.len == 0 and try_statement.finally == null) return .{ .block = body };
        var catches: std.ArrayList(tir.Catch) = .empty;
        for (try_statement.catches) |catch_clause| {
            const scope_mark = mc.scope.items.len;
            defer mc.scope.shrinkRetainingCapacity(scope_mark);
            const caught = try mc.c.arena.alloc(Type, catch_clause.types.len);
            for (catch_clause.types, caught) |syntax, *slot| {
                slot.* = try mc.resolveType(syntax);
                if (!try mc.isThrowable(slot.*)) return mc.fail(syntax.span, "incompatible types: {s} cannot be converted to Throwable", .{try mc.typeName(slot.*)});
            }
            var local_type = caught[0];
            for (caught[1..]) |other| local_type = try mc.c.commonSupertype(local_type, other);
            const local = try mc.declareLocal(catch_clause.name.text, local_type);
            try catches.append(mc.c.arena, .{
                .types = caught,
                .local = local,
                .body = try mc.checkStatements(catch_clause.body.statements),
            });
        }
        const finally: ?[]const tir.Stmt = if (try_statement.finally) |block| try mc.checkStatements(block.statements) else null;
        return .{ .@"try" = .{ .body = body, .catches = catches.items, .finally = finally } };
    }

    fn withResources(mc: *MethodChecker, resources: []const ast.Resource, block: ast.Block) Error![]const tir.Stmt {
        const c = mc.c;
        const arena = c.arena;
        const resource = resources[0];
        const span = switch (resource) {
            .declaration => |declaration| declaration.name.span,
            .expr => |value| value.span,
        };
        const value, const local = switch (resource) {
            .declaration => |declaration| blk: {
                const inferred = try isVar(c, mc.class, declaration.type);
                const declared: ?Type = if (inferred) null else try mc.resolveDeclared(declaration.modifiers, declaration.type);
                const checked = try mc.checkInitializer(declaration.init, declared);
                const local_type = declared orelse checked.type;
                const converted = try mc.coerce(checked, local_type);
                break :blk .{ converted, try mc.declareLocal(declaration.name.text, local_type) };
            },
            .expr => |expr| blk: {
                const checked = try mc.checkExpression(expr);
                break :blk .{ checked, try mc.hiddenLocal(checked.type) };
            },
        };
        const resource_type = mc.locals.items[local].type;
        const closeable = try c.findClassByQualifiedName("java.lang.AutoCloseable") orelse unreachable;
        if (!try c.isSubtype(resource_type, Type.of(closeable))) {
            return mc.fail(span, "incompatible types: try-with-resources not applicable to variable type {s}", .{try mc.typeName(resource_type)});
        }
        const throwable_type = Type.of((try c.findClassByQualifiedName("java.lang.Throwable")).?);
        const inner = if (resources.len > 1) try mc.withResources(resources[1..], block) else try mc.checkStatements(block.statements);
        const primary = try mc.hiddenLocal(throwable_type);
        const thrown = try mc.hiddenLocal(throwable_type);
        const suppressed = try mc.hiddenLocal(throwable_type);
        const read = struct {
            fn at(checker: *MethodChecker, where: ast.Span, id: tir.LocalId) Allocator.Error!*const tir.Expr {
                return checker.makeExpr(where, checker.locals.items[id].type, .{ .local = id });
            }
        }.at;
        const close = try mc.invoke(span, (try c.receiverClass(resource_type)).?, try read(mc, span, local), resource_type, "close", &.{}, &.{}, false);
        const remember = try mc.makeExpr(span, throwable_type, .{ .assign = .{ .target = .{ .local = primary }, .value = try read(mc, span, thrown) } });
        const add = try mc.invoke(span, (try c.receiverClass(throwable_type)).?, try read(mc, span, primary), throwable_type, "addSuppressed", try arena.dupe(*const tir.Expr, &.{try read(mc, span, suppressed)}), &.{}, false);
        const quiet_close: tir.Stmt = .{ .@"try" = .{
            .body = try arena.dupe(tir.Stmt, &.{.{ .expr = close }}),
            .catches = try arena.dupe(tir.Catch, &.{.{ .types = try arena.dupe(Type, &.{throwable_type}), .local = suppressed, .body = try arena.dupe(tir.Stmt, &.{.{ .expr = add }}) }}),
            .finally = null,
        } };
        const failed = try mc.checkBinary(span, .not_equal, try read(mc, span, primary), try mc.makeConstant(span, .null));
        const present = try mc.checkBinary(span, .not_equal, try read(mc, span, local), try mc.makeConstant(span, .null));
        const closing: tir.Stmt = .{ .@"if" = .{
            .condition = present,
            .then = try mc.create(tir.Stmt{ .@"if" = .{ .condition = failed, .then = try mc.create(quiet_close), .otherwise = try mc.create(tir.Stmt{ .expr = close }) } }),
            .otherwise = null,
        } };
        const guarded: tir.Stmt = .{ .@"try" = .{
            .body = inner,
            .catches = try arena.dupe(tir.Catch, &.{.{
                .types = try arena.dupe(Type, &.{throwable_type}),
                .local = thrown,
                .body = try arena.dupe(tir.Stmt, &.{ .{ .expr = remember }, .{ .throw = try read(mc, span, thrown) } }),
            }}),
            .finally = try arena.dupe(tir.Stmt, &.{closing}),
        } };
        return arena.dupe(tir.Stmt, &.{
            .{ .local = .{ .local = local, .value = value } },
            .{ .local = .{ .local = primary, .value = try mc.makeConstant(span, .null) } },
            guarded,
        });
    }

    fn checkYield(mc: *MethodChecker, span: ast.Span, value: *const ast.Expr) Error!tir.Stmt {
        var index = mc.jumps.items.len;
        while (index > 0) {
            index -= 1;
            const jump = mc.jumps.items[index];
            if (jump.kind != .switch_expression) continue;
            const yielded = try mc.create(tir.Yield{ .target = jump.target, .value = try mc.checkExpecting(value, jump.expected) });
            try jump.yields.?.append(mc.c.arena, yielded);
            return .{ .yield = yielded };
        }
        return mc.fail(span, "yield outside of switch expression", .{});
    }

    fn checkSwitch(mc: *MethodChecker, span: ast.Span, switch_syntax: ast.Switch, is_expression: bool, expected: ?Type) Error!*const tir.Switch {
        const checked_selector = try mc.checkReferenceOperand(switch_syntax.selector, hasPatternLabels(switch_syntax));
        const unboxes = if (mc.c.unboxedType(checked_selector.type)) |primitive| primitive.isIntegral() and primitive != .long and !hasPatternLabels(switch_syntax) else false;
        const selector = if (unboxes) try mc.unbox(checked_selector) else checked_selector;
        const kind: tir.SwitchKind = if (selector.type.isIntegral() and selector.type != .long)
            .integral
        else if (MethodChecker.isString(selector.type))
            .string
        else if (selector.type.isReference())
            .reference
        else
            return mc.fail(switch_syntax.selector.span, "switch on {s} isn't supported", .{try mc.typeName(selector.type)});
        const promoted = if (kind == .integral) try mc.convert(selector, .int) else selector;
        const target = mc.newTarget();
        var yields: std.ArrayList(*tir.Yield) = .empty;
        try mc.jumps.append(mc.c.arena, .{
            .label = null,
            .target = target,
            .kind = if (is_expression) .switch_expression else .switch_statement,
            .yields = &yields,
            .expected = expected,
        });
        defer _ = mc.jumps.pop();
        const subject: ?tir.LocalId = if (kind == .reference and hasPatternLabels(switch_syntax)) try mc.hiddenLocal(selector.type) else null;
        var covers: std.ArrayList([]const Cover) = .empty;
        var has_default = false;
        var has_null = false;

        const scope_mark = mc.scope.items.len;
        defer mc.scope.shrinkRetainingCapacity(scope_mark);
        var cases: std.ArrayList(tir.Case) = .empty;
        for (switch_syntax.cases) |case| {
            const case_mark = mc.scope.items.len;
            var labels: std.ArrayList(tir.CaseLabel) = .empty;
            const covers_mark = covers.items.len;
            for (case.labels) |label| try labels.append(mc.c.arena, try mc.checkCaseLabel(kind, selector.type, subject, label, &covers));
            for (labels.items) |label| switch (label) {
                .default => has_default = true,
                .null => has_null = true,
                else => {},
            };
            const guard: ?*const tir.Expr = if (case.guard) |guard| try mc.checkCondition(guard) else null;
            if (guard) |condition| if (condition.kind != .constant) covers.shrinkRetainingCapacity(covers_mark);
            const body: []const tir.Stmt = if (case.arrow) blk: {
                const statement = case.body[0];
                if (is_expression and statement.kind == .expr) {
                    const yielded = try mc.create(tir.Yield{ .target = target, .value = try mc.checkExpecting(statement.kind.expr, expected) });
                    try yields.append(mc.c.arena, yielded);
                    break :blk try mc.c.arena.dupe(tir.Stmt, &.{.{ .yield = yielded }});
                }
                break :blk try mc.checkStatements(case.body);
            } else try mc.checkStatementsInScope(case.body);
            if (case.arrow) mc.scope.shrinkRetainingCapacity(case_mark);
            try cases.append(mc.c.arena, .{ .labels = labels.items, .guard = guard, .body = body, .arrow = case.arrow });
        }

        var result: ?tir.LocalId = null;
        if (is_expression) {
            if (yields.items.len == 0) return mc.fail(span, "switch expression does not have any result expressions", .{});
            const targeted = expected != null and try mc.allConvertible(yields.items, expected.?);
            var result_type = if (targeted) expected.? else yields.items[0].value.type;
            if (!targeted) for (yields.items[1..]) |yielded| {
                const other = yielded.value.type;
                result_type = if (result_type.eql(other))
                    result_type
                else if (result_type.isNumeric() and other.isNumeric())
                    Type.binaryPromoted(result_type, other)
                else if (try mc.boxedWithNull(result_type, other)) |boxed|
                    boxed
                else if (result_type == .null)
                    other
                else if (other == .null)
                    result_type
                else if (result_type.isReference() and other.isReference())
                    try mc.c.commonSupertype(result_type, other)
                else
                    return mc.fail(yielded.value.span, "incompatible types in switch expression: {s} and {s}", .{ try mc.typeName(result_type), try mc.typeName(other) });
            };
            for (yields.items) |yielded| yielded.value = try mc.coerce(yielded.value, result_type);
            if (!has_default and !try mc.c.coversAll(&.{selector.type}, covers.items)) {
                return mc.fail(span, "the switch expression does not cover all possible input values", .{});
            }
            result = try mc.hiddenLocal(result_type);
        }
        if (!is_expression and !has_default and (has_null or hasPatternLabels(switch_syntax)) and !try mc.c.coversAll(&.{selector.type}, covers.items)) {
            return mc.fail(span, "the switch statement does not cover all possible input values", .{});
        }
        return mc.create(tir.Switch{
            .target = target,
            .selector = promoted,
            .kind = kind,
            .cases = cases.items,
            .result = result,
            .subject = subject,
            .exhaustive = is_expression or hasPatternLabels(switch_syntax),
        });
    }

    fn allConvertible(mc: *MethodChecker, yields: []const *tir.Yield, target: Type) Allocator.Error!bool {
        for (yields) |yielded| if (!try mc.convertible(yielded.value.type, target, .loose)) return false;
        return true;
    }

    fn checkCaseLabel(mc: *MethodChecker, kind: tir.SwitchKind, selector_type: Type, subject: ?tir.LocalId, label: ast.Label, covers: *std.ArrayList([]const Cover)) Error!tir.CaseLabel {
        switch (label) {
            .default => return .default,
            .type => unreachable,
            .pattern => |pattern| {
                const local = subject orelse return mc.fail(pattern.span, "patterns on {s} switches aren't supported yet", .{try mc.typeName(selector_type)});
                const checked = try mc.checkPattern(try mc.makeExpr(pattern.span, selector_type, .{ .local = local }), pattern);
                try covers.append(mc.c.arena, try mc.c.arena.dupe(Cover, &.{checked.cover}));
                return .{ .matches = checked.condition orelse try mc.makeConstant(pattern.span, .{ .boolean = true }) };
            },
            .expr => |value| {
                if (value.kind == .literal and value.kind.literal.kind == .null) return .null;
                if (value.kind == .name and selector_type == .class and mc.c.classes.items[selector_type.class.id].special == .enumeration) {
                    const field_id = mc.c.findField(selector_type.class.id, value.kind.name.text) orelse
                        return mc.fail(value.span, "an enum switch case label must be the unqualified name of an enumeration constant", .{});
                    try covers.append(mc.c.arena, try mc.c.arena.dupe(Cover, &.{.{ .constant = field_id }}));
                    return .{ .constant = try mc.makeExpr(value.span, selector_type, .{ .static_field = field_id }) };
                }
                const checked = try mc.checkExpression(value);
                switch (kind) {
                    .integral => {
                        const constant = mc.constantValue(checked) orelse return mc.fail(value.span, "constant expression required", .{});
                        return switch (constant) {
                            .int => |v| .{ .int = v },
                            .char => |v| .{ .int = v },
                            else => mc.fail(value.span, "constant expression required", .{}),
                        };
                    },
                    .string => {
                        const constant = mc.constantValue(checked) orelse return mc.fail(value.span, "constant expression required", .{});
                        if (constant != .string) return mc.fail(value.span, "constant expression required", .{});
                        return .{ .string = constant.string };
                    },
                    .reference => return .{ .constant = checked },
                }
            },
        }
    }

    pub fn constantValue(mc: *MethodChecker, value: *const tir.Expr) ?tir.Constant {
        switch (value.kind) {
            .constant => |constant| return constant,
            .static_field => |field_id| {
                if (mc.c.field_values.get(field_id)) |known| return if (known.kind == .constant) known.kind.constant else null;
                if (!mc.c.field_final.items[field_id]) return null;
                const init = (mc.c.fieldInit(field_id) catch return null) orelse return null;
                const entry = mc.c.constant_guard.getOrPut(mc.c.arena, field_id) catch return null;
                if (entry.found_existing) return null;
                defer _ = mc.c.constant_guard.remove(field_id);
                const field = mc.c.fields.items[field_id];
                var nested = MethodChecker.start(mc.c, field.owner, mc.c.pathOf(field.owner), .{
                    .name = "<constant>",
                    .owner = field.owner,
                    .kind = .static,
                    .abstract = false,
                    .private = true,
                    .params = &.{},
                    .return_type = .void,
                    .body = .unchecked,
                    .span = field.span,
                }, null) catch return null;
                const diagnostics_mark = mc.c.diagnostics.items.len;
                defer mc.c.diagnostics.shrinkRetainingCapacity(diagnostics_mark);
                const checked = nested.checkExpression(init) catch return null;
                const coerced = nested.coerce(checked, field.type) catch return null;
                return nested.constantValue(coerced);
            },
            .convert => |operand| {
                const inner = mc.constantValue(operand) orelse return null;
                return foldConversion(inner, value.type);
            },
            .unary => |unary| {
                const operand = mc.constantValue(unary.operand) orelse return null;
                return switch (unary.op) {
                    .not => if (operand == .boolean) .{ .boolean = !operand.boolean } else null,
                    .negate => switch (operand) {
                        .int => |v| .{ .int = -%v },
                        .long => |v| .{ .long = -%v },
                        else => null,
                    },
                    .complement => switch (operand) {
                        .int => |v| .{ .int = ~v },
                        .long => |v| .{ .long = ~v },
                        else => null,
                    },
                };
            },
            .binary => |binary| {
                const lhs = mc.constantValue(binary.lhs) orelse return null;
                const rhs = mc.constantValue(binary.rhs) orelse return null;
                return foldBinary(binary.op, lhs, rhs);
            },
            .logical => |logical| {
                const lhs = mc.constantValue(logical.lhs) orelse return null;
                const rhs = mc.constantValue(logical.rhs) orelse return null;
                if (lhs != .boolean or rhs != .boolean) return null;
                return .{ .boolean = if (logical.op == .@"and") lhs.boolean and rhs.boolean else lhs.boolean or rhs.boolean };
            },
            .conditional => |conditional| {
                const condition = mc.constantValue(conditional.condition) orelse return null;
                return mc.constantValue(if (condition.boolean) conditional.then else conditional.otherwise);
            },
            .concat => |parts| {
                var units: std.ArrayList(u16) = .empty;
                for (parts) |part| {
                    const constant = mc.constantValue(part) orelse return null;
                    appendConstantText(mc.c.arena, &units, constant) catch return null;
                }
                return .{ .string = units.items };
            },
            else => return null,
        }
    }

    fn comptimeFieldValue(mc: *MethodChecker, field_id: tir.FieldId, init: *const ast.Expr) Error!*const tir.Expr {
        const c = mc.c;
        if (c.field_values.get(field_id)) |known| return known;
        const field = c.fields.items[field_id];
        try comptime_eval.requireSuperset(mc, init.span);
        if (!field.static or !c.field_final.items[field_id]) return mc.fail(field.span, "a comptime field has to be static final", .{});
        const nested = c.fields_in_progress.contains(field_id);
        try c.fields_in_progress.put(c.arena, field_id, {});
        defer if (!nested) {
            _ = c.fields_in_progress.remove(field_id);
        };
        const checked = try mc.coerce(try mc.checkInitializer(init, field.type), field.type);
        const value = try comptime_eval.requireConstant(mc, checked);
        try c.field_values.put(c.arena, field_id, value);
        return value;
    }

    pub fn checkFieldInit(mc: *MethodChecker, field_id: tir.FieldId, init: *const ast.Expr) Error!*const tir.Expr {
        const field = mc.c.fields.items[field_id];
        const value = if (try mc.c.isComptimeField(field_id))
            try mc.comptimeFieldValue(field_id, init)
        else
            try mc.coerce(try mc.checkInitializer(init, field.type), field.type);
        const target: tir.Target = if (field.static)
            .{ .static_field = field_id }
        else
            .{ .field = .{ .object = try mc.thisExpr(init.span), .field = field_id } };
        return mc.makeExpr(init.span, field.type, .{ .assign = .{ .target = target, .value = value } });
    }

    pub fn appendInstanceInitializers(mc: *MethodChecker, statements: *std.ArrayList(tir.Stmt)) Allocator.Error!void {
        try mc.c.ensureTrees(mc.class);
        const builder = mc.c.classes.items[mc.class];
        for (builder.members, 0..) |member, member_index| switch (member) {
            .field => for (builder.fields.items) |field_id| {
                if (mc.c.field_members.items[field_id] != member_index or mc.c.fields.items[field_id].static) continue;
                const init = mc.c.field_inits.items[field_id] orelse continue;
                if (mc.checkFieldInit(field_id, init)) |assignment| {
                    try statements.append(mc.c.arena, .{ .expr = assignment });
                } else |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.CheckError => {},
                }
            },
            .initializer => |initializer| if (!initializer.static) {
                try statements.append(mc.c.arena, .{ .block = try mc.checkStatements(initializer.body.statements) });
            },
            else => {},
        };
    }

    pub fn implicitSuperCall(mc: *MethodChecker, span: ast.Span) Error!?*const tir.Expr {
        const super_id = mc.c.classes.items[mc.class].superclass orelse return null;
        if (super_id == types.object_id) return null;
        if (mc.c.classes.items[mc.class].special == .enumeration) return mc.invokeConstructor(span, super_id, try mc.enumHiddenArguments(span), &.{});
        return mc.invokeConstructor(span, super_id, &.{}, &.{});
    }

    fn enumHiddenArguments(mc: *MethodChecker, span: ast.Span) Allocator.Error![]*const tir.Expr {
        const hidden = try mc.c.arena.alloc(*const tir.Expr, 2);
        hidden[0] = try mc.makeExpr(span, string_type, .{ .local = 1 });
        hidden[1] = try mc.makeExpr(span, .int, .{ .local = 2 });
        return hidden;
    }

    pub fn appendComponentAssignments(mc: *MethodChecker, statements: *std.ArrayList(tir.Stmt), params: []const ast.Param) Allocator.Error!void {
        for (params, 0..) |param, index| {
            const field_id = mc.c.findField(mc.class, param.name.text) orelse continue;
            const field = mc.c.fields.items[field_id];
            const local: tir.LocalId = @intCast(index + 1);
            const value = try mc.makeExpr(param.name.span, field.type, .{ .local = local });
            const object = try mc.makeExpr(param.name.span, mc.locals.items[0].type, .{ .local = 0 });
            try statements.append(mc.c.arena, .{ .expr = try mc.makeExpr(param.name.span, field.type, .{ .assign = .{
                .target = .{ .field = .{ .object = object, .field = field_id } },
                .value = value,
            } }) });
        }
    }

    pub fn checkConstructorCall(mc: *MethodChecker, span: ast.Span, call: ast.Expr.ConstructorCall) Error!?*const tir.Expr {
        if (call.qualifier != null) return mc.fail(span, "qualified constructor calls aren't supported yet", .{});
        const target_class = switch (call.kind) {
            .this => mc.class,
            .super => mc.c.classes.items[mc.class].superclass orelse return null,
        };
        if (target_class == types.object_id and call.arguments.len == 0) return null;
        if (call.kind == .this and mc.c.classes.items[mc.class].special == .enumeration) {
            const arguments = try std.mem.concat(mc.c.arena, *const tir.Expr, &.{ try mc.enumHiddenArguments(span), try mc.checkArguments(call.arguments) });
            return mc.invokeConstructor(span, target_class, arguments, &.{});
        }
        const checked = try mc.checkArgumentsFor(try mc.constructorsOf(target_class), call.arguments, try mc.constructorReceiver(target_class), &.{}, null);
        return mc.invokeConstructor(span, target_class, checked.arguments, checked.pending);
    }

    fn constructorReceiver(mc: *MethodChecker, class: ClassId) Allocator.Error!Type {
        if (class == mc.class) return mc.c.thisType(class);
        return mc.c.classes.items[mc.class].super_type orelse Type.of(class);
    }

    fn invokeConstructor(mc: *MethodChecker, span: ast.Span, class: ClassId, declared_arguments: []*const tir.Expr, pending: []const ?*const ast.Expr) Error!*const tir.Expr {
        const hidden = if (class == mc.class) try mc.hiddenParamReads(span) else try mc.closureArguments(span, class, null);
        const chosen = try mc.selectMethod(span, try mc.constructorsOf(class), declared_arguments, .{ .receiver = try mc.constructorReceiver(class), .pending = pending }) orelse
            return mc.fail(span, "no suitable constructor found for {s}({s})", .{ mc.c.classes.items[class].name, try mc.argumentTypes(declared_arguments) });
        const arguments = try std.mem.concat(mc.c.arena, *const tir.Expr, &.{ hidden, try mc.passArguments(span, declared_arguments, chosen) });
        const constructor = chosen.method;
        return mc.makeExpr(span, .void, .{ .call = .{
            .method = constructor,
            .dispatch = .special,
            .receiver = try mc.selfExpr(span),
            .arguments = arguments,
        } });
    }

    pub fn checkExpression(mc: *MethodChecker, value: *const ast.Expr) Error!*const tir.Expr {
        return switch (try mc.checkOperand(value)) {
            .value => |checked| checked,
            .known => |known| mc.fail(value.span, "{s} only exists at comptime", .{switch (known) {
                .type => "a type",
                .field => "a field",
                .types => "a list of types",
                else => "a list of fields",
            }}),
            .class => |id| mc.fail(value.span, "expected a value, found class {s}", .{mc.c.classes.items[id].name}),
            .package => |name| mc.fail(value.span, "cannot find symbol: {s}", .{name}),
        };
    }

    fn checkOperand(mc: *MethodChecker, value: *const ast.Expr) Error!Operand {
        switch (value.kind) {
            .name => |name| return mc.resolveSimpleName(value.span, name.text),
            .field => |access| return mc.resolveMember(value.span, try mc.checkOperand(access.target), access.name.text),
            .call => return try comptime_eval.evaluate(mc, value) orelse .{ .value = try mc.checkValue(value) },
            else => return .{ .value = try mc.checkValue(value) },
        }
    }

    fn resolveSimpleName(mc: *MethodChecker, span: ast.Span, name: []const u8) Error!Operand {
        if (mc.lookupName(name)) |found| switch (found) {
            .local => |variable| if (!variable.owner.flags.items[variable.local].type_var) {
                return .{ .value = try mc.readVariable(span, variable.owner, variable.local) };
            },
            .field => |member| {
                const field = mc.c.fields.items[member.field];
                try mc.requireFieldAccess(span, member.field);
                if (field.static) return .{ .value = try mc.makeExpr(span, field.type, .{ .static_field = member.field }) };
                const object = try mc.outerThis(span, member.class, try std.fmt.allocPrint(mc.c.arena, "variable {s}", .{name}));
                const field_type = try mc.c.substitute(field.type, try mc.c.memberSubstitution(object.type, field.owner));
                return .{ .value = try mc.makeExpr(span, field_type, .{ .field = .{ .object = object, .field = member.field } }) };
            },
            .class => |id| return .{ .class = id },
            .known => |known| return if (known == .constant) .{ .value = known.constant } else .{ .known = known },
        };
        if (try comptime_eval.typeNamed(mc, span, name)) |known| return .{ .known = known };
        for (try mc.c.staticImportOwners(mc.lexicalClass(), name)) |owner| {
            const field_id = mc.c.findField(owner, name) orelse continue;
            const field = mc.c.fields.items[field_id];
            if (!field.static) continue;
            try mc.requireFieldAccess(span, field_id);
            return .{ .value = try mc.makeExpr(span, field.type, .{ .static_field = field_id }) };
        }
        if (try mc.c.findClass(mc.class, name)) |id| return mc.classOperand(span, id);
        return .{ .package = name };
    }

    fn classOperand(mc: *MethodChecker, span: ast.Span, id: ClassId) Error!Operand {
        const c = mc.c;
        if (!c.canAccessClass(mc.class, id)) return mc.fail(span, "{s}", .{try c.classAccessProblem(mc.class, id)});
        return .{ .class = id };
    }

    pub fn requireFieldAccess(mc: *MethodChecker, span: ast.Span, field_id: tir.FieldId) Error!void {
        const field = mc.c.fields.items[field_id];
        if (mc.c.canAccess(mc.class, field.owner, field.access)) return;
        return mc.fail(span, "{s}", .{try mc.c.accessProblem(field.name, field.owner, field.access)});
    }

    fn resolveMember(mc: *MethodChecker, span: ast.Span, target: Operand, name: []const u8) Error!Operand {
        switch (target) {
            .known => return mc.fail(span, "{s} isn't something a type or field has at comptime; call name(), fields(), type() or get(object)", .{name}),
            .class => |id| {
                if (try mc.c.findNested(id, name)) |nested| return mc.classOperand(span, nested);
                const field_id = mc.c.findField(id, name) orelse
                    return mc.fail(span, "cannot find symbol: {s}.{s}{s}", .{ mc.c.classes.items[id].name, name, try mc.c.whyMissing(id, name) });
                try mc.requireFieldAccess(span, field_id);
                const field = mc.c.fields.items[field_id];
                if (!field.static) return mc.fail(span, "non-static variable {s} cannot be referenced from a static context", .{name});
                return .{ .value = try mc.makeExpr(span, field.type, .{ .static_field = field_id }) };
            },
            .package => |package| {
                const qualified = try std.fmt.allocPrint(mc.c.arena, "{s}.{s}", .{ package, name });
                if (try mc.c.findClassByQualifiedName(qualified)) |id| return mc.classOperand(span, id);
                return .{ .package = qualified };
            },
            .value => |object| {
                if (object.type == .array and std.mem.eql(u8, name, "length")) {
                    return .{ .value = try mc.makeExpr(span, .int, .{ .array_length = object }) };
                }
                const class = try mc.c.receiverClass(object.type) orelse
                    return mc.fail(span, "cannot find symbol: {s} on {s}", .{ name, try mc.typeName(object.type) });
                const field_id = mc.c.findField(class, name) orelse
                    return mc.fail(span, "cannot find symbol: {s}.{s}", .{ mc.c.classes.items[class].name, name });
                try mc.requireFieldAccess(span, field_id);
                const field = mc.c.fields.items[field_id];
                if (field.static) return .{ .value = try mc.makeExpr(span, field.type, .{ .static_field = field_id }) };
                const s = try mc.c.memberSubstitution(object.type, field.owner);
                const field_type = generics.upperBound(try mc.c.substitute(field.type, s));
                return .{ .value = try mc.makeExpr(span, field_type, .{ .field = .{ .object = object, .field = field_id } }) };
            },
        }
    }

    fn checkValue(mc: *MethodChecker, value: *const ast.Expr) Error!*const tir.Expr {
        const span = value.span;
        switch (value.kind) {
            .literal => |literal| return mc.checkLiteral(span, literal),
            .call => |invocation| return mc.checkCall(span, invocation, null),
            .@"comptime" => |inner| return comptime_eval.checkValue(mc, span, inner, null),
            .unary => |unary| return mc.checkUnary(span, unary),
            .binary => |binary| {
                const lhs = try mc.checkExpression(binary.lhs);
                if (binary.op == .logical_and or binary.op == .logical_or) if (mc.knownInSpecialization(lhs)) |known| {
                    return if (known == (binary.op == .logical_or)) lhs else mc.checkCondition(binary.rhs);
                };
                return mc.checkBinary(span, binary.op, lhs, try mc.checkExpression(binary.rhs));
            },
            .assign => |assign| return mc.checkAssign(span, assign),
            .conditional => |conditional| return mc.checkConditional(span, conditional, null),
            .cast => |cast| return mc.checkCast(span, cast),
            .this => |qualifier| {
                const outer = qualifier orelse return mc.thisExpr(span);
                return switch (try mc.checkOperand(outer)) {
                    .class => |id| mc.enclosingInstance(span, id, "variable this", .exact),
                    else => mc.fail(span, "qualified this needs a class name", .{}),
                };
            },
            .class_literal => |syntax| return mc.checkClassLiteral(span, syntax),
            .lambda, .method_ref => return mc.fail(span, "{s} needs a target type; assign it to a functional interface", .{if (value.kind == .lambda) "a lambda expression" else "a method reference"}),
            .new => |new| return mc.checkNew(span, new, null),
            .new_array => |new| return mc.checkNewArray(span, new),
            .index => |index| {
                const array = try mc.checkExpression(index.target);
                if (array.type != .array) return mc.fail(span, "array required, but {s} found", .{try mc.typeName(array.type)});
                const position = try mc.checkExpression(index.index);
                const converted = try mc.convertIndex(position);
                return mc.makeExpr(span, array.type.array.*, .{ .index = .{ .array = array, .index = converted } });
            },
            .instanceof => |test_expr| return mc.checkInstanceof(span, test_expr),
            .@"switch" => |switch_syntax| {
                return mc.checkSwitchValue(span, switch_syntax, null);
            },
            .array_initializer => return mc.fail(span, "array initializer needs an explicit target type", .{}),
            .constructor_call => return mc.fail(span, "call to {s}() must be the first statement in a constructor", .{@tagName(value.kind.constructor_call.kind)}),
            .name, .field => unreachable,
            else => return mc.fail(span, "{s} expressions aren't supported yet", .{@tagName(value.kind)}),
        }
    }

    pub fn checkSwitchValue(mc: *MethodChecker, span: ast.Span, syntax: ast.Switch, expected: ?Type) Error!*const tir.Expr {
        const checked = try mc.checkSwitch(span, syntax, true, expected);
        return mc.makeExpr(span, mc.locals.items[checked.result.?].type, .{ .switch_value = checked });
    }

    fn convertIndex(mc: *MethodChecker, boxed_position: *const tir.Expr) Error!*const tir.Expr {
        const position = try mc.unboxed(boxed_position);
        if (!position.type.isIntegral() or position.type == .long) {
            return mc.fail(position.span, "incompatible types: {s} cannot be converted to int", .{try mc.typeName(position.type)});
        }
        return mc.convert(position, .int);
    }

    fn checkNew(mc: *MethodChecker, span: ast.Span, new: ast.Expr.New, expected: ?Type) Error!*const tir.Expr {
        if (new.body != null) return mc.checkAnonymous(span, new, expected, null);
        const explicit_outer: ?*const tir.Expr = if (new.outer) |outer| try mc.checkExpression(outer) else null;
        const diamond = isDiamond(new.type);
        const created = if (explicit_outer) |outer| try mc.memberClassOf(outer, new.type) else try mc.c.resolveTypeWith(mc.class, mc.type_names, new.type, if (diamond) .bare else .reject);
        if (created != .class) return mc.fail(span, "cannot instantiate {s}", .{try mc.typeName(created)});
        return mc.createObject(span, new, created, if (diamond) expected else null, diamond, explicit_outer);
    }

    fn createObject(mc: *MethodChecker, span: ast.Span, new: ast.Expr.New, created: Type, expected: ?Type, diamond: bool, explicit_outer: ?*const tir.Expr) Error!*const tir.Expr {
        const id = created.class.id;
        const class = mc.c.classes.items[id];
        if (class.abstract) return mc.fail(span, "{s} is abstract; cannot be instantiated", .{class.name});
        if (id == types.string_id) return mc.checkStringCreation(span, new.arguments);
        if (diamond and class.type_params.len == 0) return mc.fail(span, "cannot use '<>' with non-generic class {s}", .{class.name});
        if (explicit_outer != null and (class.closure == null or class.closure.?.outer == null)) {
            return mc.fail(span, "qualified new of static class {s}", .{class.name});
        }
        if (diamond) if (try mc.primitiveTarget(id, expected)) |target| return mc.createObject(span, new, target, null, false, explicit_outer);
        const candidates = try mc.constructorsOf(id);
        const checked = try mc.checkArgumentsFor(candidates, new.arguments, if (diamond) null else created, if (diamond) class.type_params else &.{}, null);
        const arguments = checked.arguments;
        const context: CallContext = if (diamond)
            .{ .diamond = id, .expected = expected, .pending = checked.pending }
        else
            .{ .receiver = created, .pending = checked.pending };
        const chosen = try mc.selectMethod(span, candidates, arguments, context) orelse
            return mc.fail(span, "no suitable constructor found for {s}({s})", .{ class.name, try mc.argumentTypes(arguments) });
        if (diamond and anyPrimitive(chosen.class_args)) {
            return mc.createObject(span, new, try mc.c.genericType(id, chosen.class_args), null, false, explicit_outer);
        }
        const passed = try mc.passArguments(span, arguments, chosen);
        const created_type: Type = if (diamond) .{ .class = .{ .id = id, .args = chosen.class_args } } else created;
        const hidden = try mc.closureArguments(span, id, explicit_outer);
        return mc.makeExpr(span, created_type, .{ .new_object = .{
            .class = id,
            .constructor = chosen.method,
            .arguments = try std.mem.concat(mc.c.arena, *const tir.Expr, &.{ hidden, passed }),
            .runtime = if (class.type_params.len > 0) try mc.runtimeType(span, created_type) else null,
        } });
    }

    fn primitiveTarget(mc: *MethodChecker, id: ClassId, expected: ?Type) Allocator.Error!?Type {
        const target = expected orelse return null;
        if (target != .class or mc.c.classes.items[target.class.id].origin == null) return null;
        const inferred = try mc.c.inferFromSupertype(id, target);
        if (inferred != .class or mc.c.classes.items[inferred.class.id].origin == null) return null;
        for (inferred.class.args) |arg| if (arg == .wildcard) return null;
        return inferred;
    }

    fn checkStringCreation(mc: *MethodChecker, span: ast.Span, syntax: []const *const ast.Expr) Error!*const tir.Expr {
        const candidates = try mc.collectMethods(types.string_id, "$new");
        const checked = try mc.checkArgumentsFor(candidates, syntax, null, &.{}, null);
        const chosen = try mc.selectMethod(span, candidates, checked.arguments, .{ .pending = checked.pending, .trusted = true }) orelse
            return mc.fail(span, "no suitable constructor found for String({s})", .{try mc.argumentTypes(checked.arguments)});
        return mc.finishCall(span, chosen, null, checked.arguments, false);
    }

    fn memberClassOf(mc: *MethodChecker, outer: *const tir.Expr, syntax: ast.Type) Error!Type {
        const outer_class = try mc.c.receiverClass(outer.type) orelse return mc.fail(syntax.span, "{s} has no member classes", .{try mc.typeName(outer.type)});
        if (syntax.kind != .named or syntax.kind.named.len != 1) return mc.fail(syntax.span, "qualified new needs a simple class name", .{});
        const segment = syntax.kind.named[0];
        if (segment.arguments != null) return mc.fail(syntax.span, "type arguments in qualified new aren't supported yet", .{});
        const id = try mc.c.findMemberType(outer_class, segment.name.text) orelse
            return mc.fail(syntax.span, "cannot find class {s} in {s}", .{ segment.name.text, mc.c.classes.items[outer_class].name });
        const builder = mc.c.classes.items[id];
        if (builder.type_params.len > builder.outer_param_count) return mc.fail(syntax.span, "generic inner class creation through a qualified new isn't supported yet", .{});
        if (builder.outer_param_count == 0) return Type.of(id);
        const view = try mc.c.asGeneric(outer.type, builder.enclosing.?) orelse return Type.of(id);
        return mc.c.genericType(id, try mc.c.expandArgs(view));
    }

    fn constructorsOf(mc: *MethodChecker, class: ClassId) Allocator.Error![]const tir.MethodId {
        var candidates: std.ArrayList(tir.MethodId) = .empty;
        for (mc.c.classes.items[class].methods.items) |method_id| {
            if (mc.c.methods.items[method_id].kind == .constructor) try candidates.append(mc.c.arena, method_id);
        }
        return candidates.items;
    }

    fn checkNewArray(mc: *MethodChecker, span: ast.Span, new: ast.Expr.NewArray) Error!*const tir.Expr {
        const element = try mc.resolveType(new.element);
        const array_type = try mc.c.arrayOf(element, @intCast(new.dimensions.len + new.extra_dimensions));
        const generic = isGenericArrayElement(element);
        if (generic and !mc.superset()) return mc.fail(span, "generic array creation of {s} needs a .javai file", .{try mc.typeName(array_type)});
        if (new.initializer) |elements| {
            if (generic and hasTypeVars(element)) return mc.fail(span, "array initializers of type variables aren't supported yet", .{});
            return mc.checkArrayLiteral(span, array_type, elements);
        }
        const lengths = try mc.c.arena.alloc(*const tir.Expr, new.dimensions.len);
        for (new.dimensions, lengths) |dimension, *length| length.* = try mc.convertIndex(try mc.checkExpression(dimension));
        if (hasTypeVars(element)) {
            if (lengths.len != 1 or new.extra_dimensions != 0) return mc.fail(span, "multi-dimensional arrays of type variables aren't supported yet", .{});
            return mc.makeExpr(span, array_type, .{ .new_array = .{ .lengths = lengths, .element = try mc.runtimeType(span, element) } });
        }
        return mc.makeExpr(span, array_type, .{ .new_array = .{ .lengths = lengths } });
    }

    fn checkInstanceof(mc: *MethodChecker, span: ast.Span, test_expr: ast.Expr.InstanceOf) Error!*const tir.Expr {
        const operand = try mc.checkReferenceOperand(test_expr.operand, true);
        if (!operand.type.isReference()) return mc.fail(span, "unexpected type: required reference, found {s}", .{try mc.typeName(operand.type)});
        switch (test_expr.target) {
            .type => |syntax| return mc.typeTest(span, operand, try mc.c.resolveTypeWith(mc.class, mc.type_names, syntax, .wildcards), null),
            .pattern => |pattern| switch (pattern.kind) {
                .binding => |binding| {
                    const tested = try mc.c.resolveTypeWith(mc.class, mc.type_names, binding.type, .wildcards);
                    return mc.typeTest(span, operand, tested, if (isUnnamed(binding.name)) null else binding.name.text);
                },
                else => {
                    const subject = try mc.hiddenLocal(operand.type);
                    const bound = try mc.bindLocal(span, subject, operand);
                    const matched = try mc.checkPattern(try mc.makeExpr(span, operand.type, .{ .local = subject }), pattern);
                    return mc.both(span, bound, matched.condition);
                },
            },
        }
    }

    fn checkReferenceOperand(mc: *MethodChecker, value: *const ast.Expr, boxes: bool) Error!*const tir.Expr {
        const found = try mc.checkExpression(value);
        return if (boxes and mc.c.specialization != null and found.type.isPrimitive()) mc.box(found) else found;
    }

    fn typeTest(mc: *MethodChecker, span: ast.Span, operand: *const tir.Expr, tested: Type, binding_name: ?[]const u8) Error!*const tir.Expr {
        if (tested.isPrimitive()) return mc.primitiveTest(span, operand, tested, binding_name);
        if (mc.c.specialization != null and mc.c.unboxedType(operand.type) != null and !try mc.c.castable(operand.type, tested)) {
            const never = try mc.makeConstant(span, .{ .boolean = false });
            const bound = try mc.bindLocal(span, try mc.hiddenLocal(operand.type), operand);
            if (binding_name) |name| _ = try mc.declareLocal(name, tested);
            return mc.both(span, bound, never);
        }
        if (!try mc.c.castable(operand.type, tested)) return mc.fail(span, "incompatible types: {s} cannot be converted to {s}", .{ try mc.typeName(operand.type), try mc.typeName(tested) });
        if (hasBoundedWildcard(tested)) return mc.uncheckedCast(span, operand.type, tested);
        if (!mc.superset() and !try mc.c.checkedAtRuntime(operand.type, tested)) {
            return mc.fail(span, "instanceof {s} needs a .javai file; javac can't check it at runtime", .{try mc.typeName(tested)});
        }
        const runtime: ?tir.RuntimeType = if (hasTypeVars(tested)) try mc.runtimeType(span, tested) else null;
        const binding: ?tir.LocalId = if (binding_name) |name| try mc.declareLocal(name, tested) else null;
        return mc.makeExpr(span, .boolean, .{ .instanceof = .{ .operand = operand, .target = tested, .binding = binding, .runtime = runtime } });
    }

    fn primitiveTest(mc: *MethodChecker, span: ast.Span, operand: *const tir.Expr, tested: Type, binding_name: ?[]const u8) Error!*const tir.Expr {
        if (mc.c.specialization == null) return mc.fail(span, "primitive patterns aren't supported yet", .{});
        const boxed = (try mc.c.boxedType(tested)).?;
        const name = binding_name orelse return mc.makeExpr(span, .boolean, .{ .instanceof = .{ .operand = operand, .target = boxed, .binding = null } });
        const held = try mc.hiddenLocal(boxed);
        const test_expr = try mc.makeExpr(span, .boolean, .{ .instanceof = .{ .operand = operand, .target = boxed, .binding = held } });
        const unboxed_value = try mc.unbox(try mc.makeExpr(span, boxed, .{ .local = held }));
        return mc.both(span, test_expr, try mc.bindLocal(span, try mc.declareLocal(name, tested), unboxed_value));
    }

    fn bindLocal(mc: *MethodChecker, span: ast.Span, local: tir.LocalId, value: *const tir.Expr) Allocator.Error!*const tir.Expr {
        return mc.makeExpr(span, .boolean, .{ .bind = .{ .local = local, .value = value } });
    }

    fn both(mc: *MethodChecker, span: ast.Span, first: *const tir.Expr, second: ?*const tir.Expr) Allocator.Error!*const tir.Expr {
        const rest = second orelse return first;
        if (first.kind == .logical and first.kind.logical.op == .@"and") {
            return mc.both(span, first.kind.logical.lhs, try mc.both(span, first.kind.logical.rhs, rest));
        }
        return mc.makeExpr(span, .boolean, .{ .logical = .{ .op = .@"and", .lhs = first, .rhs = rest } });
    }

    fn checkPattern(mc: *MethodChecker, subject: *const tir.Expr, pattern: ast.Pattern) Error!CheckedPattern {
        switch (pattern.kind) {
            .any => return .{ .condition = null, .cover = .any },
            .record => |record| return mc.checkRecordPattern(subject, pattern.span, record),
            .binding => |binding| {
                const inferred = try isVar(mc.c, mc.class, binding.type);
                const tested = if (inferred) subject.type else try mc.c.resolveTypeWith(mc.class, mc.type_names, binding.type, .wildcards);
                const total = tested.eql(subject.type) or (tested.isReference() and try mc.c.isSubtype(subject.type, tested));
                const name: ?[]const u8 = if (isUnnamed(binding.name)) null else binding.name.text;
                if (total) return .{
                    .condition = if (name) |text| try mc.bindLocal(pattern.span, try mc.declareLocal(text, tested), subject) else null,
                    .cover = .any,
                };
                if (subject.type.isPrimitive() or (tested.isPrimitive() and mc.c.specialization == null)) {
                    return mc.fail(pattern.span, "incompatible types: {s} cannot be converted to {s}", .{ try mc.typeName(subject.type), try mc.typeName(tested) });
                }
                return .{ .condition = try mc.typeTest(pattern.span, subject, tested, name), .cover = .{ .type = tested } };
            },
        }
    }

    fn checkRecordPattern(mc: *MethodChecker, subject: *const tir.Expr, span: ast.Span, pattern: ast.Pattern.Record) Error!CheckedPattern {
        const c = mc.c;
        const named = try c.resolveTypeWith(mc.class, mc.type_names, pattern.type, .wildcards);
        if (named != .class or c.classes.items[named.class.id].special != .record) {
            return mc.fail(span, "deconstruction patterns can only be applied to records, not {s}", .{try mc.typeName(named)});
        }
        if (!subject.type.isReference() or !try c.castable(subject.type, named)) {
            return mc.fail(span, "incompatible types: {s} cannot be converted to {s}", .{ try mc.typeName(subject.type), try mc.typeName(named) });
        }
        const origin = c.originOf(named.class.id);
        const explicit = hasTypeArguments(pattern.type);
        const record = if (explicit) named else try c.inferFromSupertype(origin, subject.type);
        const components = try c.componentTypes(record);
        if (components.len != pattern.components.len) {
            return mc.fail(span, "incorrect number of nested patterns; {s} has {d} components, found {d}", .{ try mc.typeName(record), components.len, pattern.components.len });
        }
        const held = try mc.hiddenLocal(record);
        if (explicit and !mc.superset() and !try c.checkedAtRuntime(subject.type, named)) return mc.uncheckedCast(span, subject.type, named);
        const test_expr = try mc.makeExpr(span, .boolean, .{ .instanceof = .{
            .operand = subject,
            .target = if (explicit) record else Type.of(record.class.id),
            .binding = held,
            .runtime = if (explicit and hasTypeVars(record)) try mc.runtimeType(span, record) else null,
        } });
        const parts = try c.arena.alloc(Cover, components.len);
        var condition: *const tir.Expr = test_expr;
        for (pattern.components, components, (try c.declOf(origin)).?.components, parts) |nested, component_type, component, *part| {
            part.* = .any;
            if (nested.kind == .any) continue;
            const value = try mc.makeExpr(nested.span, component_type, .{ .call = .{
                .method = c.findMethod(record.class.id, component.name.text, &.{}).?,
                .dispatch = .special,
                .receiver = try mc.makeExpr(nested.span, record, .{ .local = held }),
                .arguments = &.{},
            } });
            const local = try mc.hiddenLocal(component_type);
            condition = try mc.both(span, condition, try mc.bindLocal(nested.span, local, value));
            const checked = try mc.checkPattern(try mc.makeExpr(nested.span, component_type, .{ .local = local }), nested);
            condition = try mc.both(span, condition, checked.condition);
            part.* = checked.cover;
        }
        return .{ .condition = condition, .cover = .{ .record = .{ .class = origin, .parts = parts } } };
    }

    fn checkLiteral(mc: *MethodChecker, span: ast.Span, literal: ast.Expr.Literal) Error!*const tir.Expr {
        const arena = mc.c.arena;
        switch (literal.kind) {
            .integer => {
                const integer = literals.parseInteger(literal.text) catch |err| return mc.literalError(span, err);
                if (integer.is_long) return mc.makeConstant(span, .{ .long = @bitCast(integer.value) });
                if (integer.is_decimal and integer.value == 1 << 31) return mc.fail(span, "integer number too large", .{});
                return mc.makeConstant(span, .{ .int = @bitCast(@as(u32, @truncate(integer.value))) });
            },
            .floating => return mc.makeConstant(span, switch (literals.parseFloating(literal.text) catch |err| return mc.literalError(span, err)) {
                .float => |v| .{ .float = v },
                .double => |v| .{ .double = v },
            }),
            .char => return mc.makeConstant(span, .{ .char = literals.decodeChar(arena, literal.text) catch |err| return mc.literalError(span, err) }),
            .string => return mc.makeConstant(span, .{ .string = literals.decodeString(arena, literal.text) catch |err| return mc.literalError(span, err) }),
            .text_block => return mc.makeConstant(span, .{ .string = literals.decodeTextBlock(arena, literal.text) catch |err| return mc.literalError(span, err) }),
            .true => return mc.makeConstant(span, .{ .boolean = true }),
            .false => return mc.makeConstant(span, .{ .boolean = false }),
            .null => return mc.makeConstant(span, .null),
        }
    }

    fn literalError(mc: *MethodChecker, span: ast.Span, err: literals.Error) Error {
        return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.OutOfRange => mc.fail(span, "number too large", .{}),
            error.InvalidLiteral => mc.fail(span, "malformed literal", .{}),
        };
    }

    fn negatedLiteral(mc: *MethodChecker, span: ast.Span, operand: *const ast.Expr) Error!?*const tir.Expr {
        if (operand.kind != .literal or operand.kind.literal.kind != .integer) return null;
        const integer = literals.parseInteger(operand.kind.literal.text) catch return null;
        if (!integer.is_decimal) return null;
        if (!integer.is_long and integer.value == 1 << 31) return try mc.makeConstant(span, .{ .int = std.math.minInt(i32) });
        if (integer.is_long and integer.value == 1 << 63) return try mc.makeConstant(span, .{ .long = std.math.minInt(i64) });
        return null;
    }

    fn checkUnary(mc: *MethodChecker, span: ast.Span, unary: ast.Expr.Unary) Error!*const tir.Expr {
        switch (unary.op) {
            .pre_increment, .pre_decrement, .post_increment, .post_decrement => {
                const variable = try mc.checkVariable(unary.operand);
                const boxing = try mc.boxingFor(variable.type);
                const arithmetic_type = if (boxing) |found| found.primitive else variable.type;
                if (!arithmetic_type.isNumeric()) return mc.fail(span, "bad operand type {s} for {s}", .{ try mc.typeName(variable.type), @tagName(unary.op) });
                const delta: i8 = if (unary.op == .pre_increment or unary.op == .post_increment) 1 else -1;
                const prefix = unary.op == .pre_increment or unary.op == .pre_decrement;
                return mc.makeExpr(span, variable.type, .{ .increment = .{ .target = variable.target, .delta = delta, .prefix = prefix, .boxing = boxing } });
            },
            .negate => if (try mc.negatedLiteral(span, unary.operand)) |folded| return folded,
            else => {},
        }
        const operand = try mc.unboxed(try mc.checkExpression(unary.operand));
        switch (unary.op) {
            .not => {
                if (operand.type != .boolean) return mc.fail(span, "bad operand type {s} for '!'", .{try mc.typeName(operand.type)});
                if (operand.kind == .constant) return mc.makeConstant(span, .{ .boolean = !operand.kind.constant.boolean });
                return mc.makeExpr(span, .boolean, .{ .unary = .{ .op = .not, .operand = operand } });
            },
            .plus, .negate => {
                if (!operand.type.isNumeric()) return mc.fail(span, "bad operand type {s} for unary operator", .{try mc.typeName(operand.type)});
                const promoted = try mc.convert(operand, operand.type.unaryPromoted());
                if (unary.op == .plus) return promoted;
                return switch (promoted.kind) {
                    .constant => |constant| switch (constant) {
                        .int => |v| mc.makeConstant(span, .{ .int = -%v }),
                        .long => |v| mc.makeConstant(span, .{ .long = -%v }),
                        .float => |v| mc.makeConstant(span, .{ .float = -v }),
                        .double => |v| mc.makeConstant(span, .{ .double = -v }),
                        else => unreachable,
                    },
                    else => mc.makeExpr(span, promoted.type, .{ .unary = .{ .op = .negate, .operand = promoted } }),
                };
            },
            .complement => {
                if (!operand.type.isIntegral()) return mc.fail(span, "bad operand type {s} for '~'", .{try mc.typeName(operand.type)});
                const promoted = try mc.convert(operand, operand.type.unaryPromoted());
                return mc.makeExpr(span, promoted.type, .{ .unary = .{ .op = .complement, .operand = promoted } });
            },
            else => unreachable,
        }
    }

    fn checkVariable(mc: *MethodChecker, value: *const ast.Expr) Error!VariableTarget {
        if (value.kind == .name) if (mc.lookupName(value.kind.name.text)) |found| if (found == .local and found.local.owner != mc) {
            const lambda = mc.c.classes.items[mc.class].closure != null and mc.c.classes.items[mc.class].closure.?.lambda;
            return mc.fail(value.span, "local variables referenced from {s} must be final or effectively final", .{if (lambda) "a lambda expression" else "an inner class"});
        };
        const checked = try mc.checkExpression(value);
        if (checked.kind == .local) mc.flags.items[checked.kind.local].assignments += 1;
        return switch (checked.kind) {
            .local => |id| .{ .target = .{ .local = id }, .type = checked.type },
            .static_field => |id| .{ .target = .{ .static_field = id }, .type = checked.type },
            .field => |access| .{ .target = .{ .field = access }, .type = checked.type },
            .index => |index| .{ .target = .{ .index = index }, .type = checked.type },
            else => mc.fail(value.span, "unexpected type: required variable, found value", .{}),
        };
    }

    fn isString(t: Type) bool {
        return t == .class and t.class.id == types.string_id;
    }

    fn checkBinary(mc: *MethodChecker, span: ast.Span, op: ast.Expr.BinaryOp, boxed_lhs: *const tir.Expr, boxed_rhs: *const tir.Expr) Error!*const tir.Expr {
        if (op == .add and (isString(boxed_lhs.type) or isString(boxed_rhs.type))) return mc.checkConcat(span, boxed_lhs, boxed_rhs);
        if (mc.c.specialization != null and (op == .equal or op == .not_equal)) {
            if (try mc.compareWithReference(span, op, boxed_lhs, boxed_rhs)) |compared| return compared;
        }
        const lhs_box = mc.c.unboxedType(boxed_lhs.type) != null;
        const rhs_box = mc.c.unboxedType(boxed_rhs.type) != null;
        const identity = (op == .equal or op == .not_equal) and boxed_lhs.type.isReference() and boxed_rhs.type.isReference();
        if (identity and lhs_box and rhs_box) {
            return mc.fail(span, "'{s}' on boxed {s} values compares identity; use equals() or unbox first", .{ if (op == .equal) "==" else "!=", try mc.typeName(boxed_lhs.type) });
        }
        const lhs = if (identity) boxed_lhs else try mc.unboxed(boxed_lhs);
        const rhs = if (identity) boxed_rhs else try mc.unboxed(boxed_rhs);
        switch (op) {
            .logical_and, .logical_or => {
                if (lhs.type != .boolean or rhs.type != .boolean) return mc.badOperands(span, op, lhs, rhs);
                const logical_op: @FieldType(tir.Logical, "op") = if (op == .logical_and) .@"and" else .@"or";
                return mc.makeExpr(span, .boolean, .{ .logical = .{ .op = logical_op, .lhs = lhs, .rhs = rhs } });
            },
            .add => if (isString(lhs.type) or isString(rhs.type)) return mc.checkConcat(span, lhs, rhs),
            else => {},
        }
        const tir_op = binaryOp(op);
        if (tir_op.isShift()) {
            if (!lhs.type.isIntegral() or !rhs.type.isIntegral()) return mc.badOperands(span, op, lhs, rhs);
            const promoted = try mc.convert(lhs, lhs.type.unaryPromoted());
            const count = try mc.convert(rhs, .int);
            return mc.makeExpr(span, promoted.type, .{ .binary = .{ .op = tir_op, .operand_type = promoted.type, .lhs = promoted, .rhs = count } });
        }
        if (lhs.type == .boolean and rhs.type == .boolean) {
            switch (tir_op) {
                .equal, .not_equal, .bit_and, .bit_or, .bit_xor => {},
                else => return mc.badOperands(span, op, lhs, rhs),
            }
            return mc.makeExpr(span, .boolean, .{ .binary = .{ .op = tir_op, .operand_type = .boolean, .lhs = lhs, .rhs = rhs } });
        }
        if (lhs.type.isReference() and rhs.type.isReference() and (tir_op == .equal or tir_op == .not_equal)) {
            if (!try mc.c.castable(lhs.type, rhs.type) and lhs.type != .null and rhs.type != .null) return mc.badOperands(span, op, lhs, rhs);
            return mc.makeExpr(span, .boolean, .{ .binary = .{ .op = tir_op, .operand_type = object_type, .lhs = lhs, .rhs = rhs } });
        }
        if (!lhs.type.isNumeric() or !rhs.type.isNumeric()) return mc.badOperands(span, op, lhs, rhs);
        const is_bitwise = tir_op == .bit_and or tir_op == .bit_or or tir_op == .bit_xor;
        if (is_bitwise and (!lhs.type.isIntegral() or !rhs.type.isIntegral())) return mc.badOperands(span, op, lhs, rhs);
        const operand_type = Type.binaryPromoted(lhs.type, rhs.type);
        const result_type: Type = if (tir_op.isComparison()) .boolean else operand_type;
        return mc.makeExpr(span, result_type, .{ .binary = .{
            .op = tir_op,
            .operand_type = operand_type,
            .lhs = try mc.convert(lhs, operand_type),
            .rhs = try mc.convert(rhs, operand_type),
        } });
    }

    fn knownInSpecialization(mc: *const MethodChecker, condition: *const tir.Expr) ?bool {
        if (mc.c.specialization == null or condition.kind != .constant) return null;
        return if (condition.kind.constant == .boolean) condition.kind.constant.boolean else null;
    }

    fn branchAfterEffect(mc: *MethodChecker, condition: *const tir.Expr, branch: ast.If) Error!?tir.Stmt {
        const known, const effect = switch (condition.kind) {
            .bind => .{ true, condition },
            .logical => |logical| if (logical.op == .@"and" and logical.lhs.kind == .bind) .{ mc.knownInSpecialization(logical.rhs) orelse return null, logical.lhs } else return null,
            else => return null,
        };
        const taken: ?*const ast.Stmt = if (known) branch.then else branch.otherwise;
        const body: tir.Stmt = if (taken) |statement| (try mc.checkNestedStatement(statement)).* else .{ .block = &.{} };
        return .{ .block = try mc.c.arena.dupe(tir.Stmt, &.{ .{ .expr = effect }, body }) };
    }

    fn compareWithReference(mc: *MethodChecker, span: ast.Span, op: ast.Expr.BinaryOp, lhs: *const tir.Expr, rhs: *const tir.Expr) Error!?*const tir.Expr {
        if (lhs.type.isPrimitive() == rhs.type.isPrimitive()) return null;
        const primitive, const reference = if (lhs.type.isPrimitive()) .{ lhs, rhs } else .{ rhs, lhs };
        if (!reference.type.isReference() or mc.c.unboxedType(reference.type) != null) return null;
        const same = try mc.sameValue(span, primitive, reference);
        if (op == .equal) return same;
        return switch (same.kind) {
            .constant => |constant| try mc.makeConstant(span, .{ .boolean = !constant.boolean }),
            .logical => |logical| if (logical.lhs.kind == .bind and logical.rhs.kind == .constant) logical.lhs else try mc.makeExpr(span, .boolean, .{ .unary = .{ .op = .not, .operand = same } }),
            else => try mc.makeExpr(span, .boolean, .{ .unary = .{ .op = .not, .operand = same } }),
        };
    }

    fn sameValue(mc: *MethodChecker, span: ast.Span, primitive: *const tir.Expr, reference: *const tir.Expr) Error!*const tir.Expr {
        const boxed = (try mc.c.boxedType(primitive.type)).?;
        const never = reference.type == .null or !try mc.c.castable(reference.type, boxed);
        const different = try mc.makeConstant(span, .{ .boolean = false });
        if (never and isPure(primitive) and isPure(reference)) return different;
        const pure = isPure(primitive);
        const value_local = if (pure) null else try mc.hiddenLocal(primitive.type);
        const value = if (value_local) |local| try mc.makeExpr(span, primitive.type, .{ .local = local }) else primitive;
        const held = try mc.hiddenLocal(boxed);
        const matched = if (never) different else blk: {
            const test_expr = try mc.makeExpr(span, .boolean, .{ .instanceof = .{ .operand = reference, .target = boxed, .binding = held } });
            const unboxed_value = try mc.unbox(try mc.makeExpr(span, boxed, .{ .local = held }));
            break :blk try mc.both(span, test_expr, try mc.equalPrimitives(span, unboxed_value, value));
        };
        if (value_local) |local| return mc.both(span, try mc.bindLocal(span, local, primitive), matched);
        return matched;
    }

    fn equalPrimitives(mc: *MethodChecker, span: ast.Span, lhs: *const tir.Expr, rhs: *const tir.Expr) Error!*const tir.Expr {
        if (lhs.type != .float and lhs.type != .double) return mc.checkBinary(span, .equal, lhs, rhs);
        const boxed = (try mc.c.boxedType(lhs.type)).?;
        const compared = try mc.callStatic(span, mc.c.findMethod(boxed.class.id, "compare", &.{ lhs.type, lhs.type }).?, &.{ lhs, rhs });
        return mc.checkBinary(span, .equal, compared, try mc.makeConstant(span, .{ .int = 0 }));
    }

    fn equalValues(mc: *MethodChecker, span: ast.Span, class: ClassId, name: []const u8, arguments: []const *const tir.Expr) Error!?*const tir.Expr {
        if (mc.c.specialization == null or arguments.len != 2 or !std.mem.eql(u8, name, "equals")) return null;
        if (!std.mem.eql(u8, mc.c.classes.items[class].binary_name, "java.util.Objects")) return null;
        const lhs = arguments[0];
        const rhs = arguments[1];
        if (lhs.type.isPrimitive() and lhs.type.eql(rhs.type)) return try mc.equalPrimitives(span, lhs, rhs);
        if (lhs.type.isPrimitive() and rhs.type.isReference()) return try mc.sameValue(span, lhs, rhs);
        if (rhs.type.isPrimitive() and lhs.type.isReference()) return try mc.sameValue(span, rhs, lhs);
        return null;
    }

    fn callOnPrimitive(mc: *MethodChecker, span: ast.Span, object: *const tir.Expr, invocation: ast.Expr.Call) Error!?*const tir.Expr {
        const name = invocation.name.text;
        const boxed = (try mc.c.boxedType(object.type)) orelse return null;
        if (invocation.arguments.len == 0) {
            if (!std.mem.eql(u8, name, "hashCode") and !std.mem.eql(u8, name, "toString")) return null;
            const method_id = mc.c.findMethod(boxed.class.id, name, &.{object.type}) orelse return null;
            return try mc.callStatic(span, method_id, &.{object});
        }
        if (invocation.arguments.len != 1) return null;
        const equality = std.mem.eql(u8, name, "equals");
        if (!equality and !std.mem.eql(u8, name, "compareTo")) return null;
        const argument = try mc.checkExpression(invocation.arguments[0]);
        if (!argument.type.eql(object.type)) return null;
        if (equality) return try mc.equalPrimitives(span, object, argument);
        const compare = mc.c.findMethod(boxed.class.id, "compare", &.{ object.type, object.type }) orelse return null;
        return try mc.callStatic(span, compare, &.{ object, argument });
    }

    fn cloneArray(mc: *MethodChecker, span: ast.Span, array: *const tir.Expr) Error!*const tir.Expr {
        const runtime = try mc.c.findClassByQualifiedName("java.lang.JavaiRuntime") orelse return mc.fail(span, "java.lang.JavaiRuntime is missing", .{});
        const copy = mc.c.findMethod(runtime, "shallowCopy", &.{object_type}) orelse return mc.fail(span, "JavaiRuntime.shallowCopy is missing", .{});
        return mc.makeExpr(span, array.type, .{ .cast = try mc.callStatic(span, copy, &.{array}) });
    }

    fn callStatic(mc: *MethodChecker, span: ast.Span, method_id: tir.MethodId, arguments: []const *const tir.Expr) Error!*const tir.Expr {
        return mc.makeExpr(span, mc.c.methods.items[method_id].return_type, .{ .call = .{
            .method = method_id,
            .dispatch = .static,
            .receiver = null,
            .arguments = try mc.c.arena.dupe(*const tir.Expr, arguments),
        } });
    }

    fn badOperands(mc: *MethodChecker, span: ast.Span, op: ast.Expr.BinaryOp, lhs: *const tir.Expr, rhs: *const tir.Expr) Error {
        return mc.fail(span, "bad operand types for {s}: {s} and {s}", .{ @tagName(op), try mc.typeName(lhs.type), try mc.typeName(rhs.type) });
    }

    fn checkConcat(mc: *MethodChecker, span: ast.Span, lhs: *const tir.Expr, rhs: *const tir.Expr) Error!*const tir.Expr {
        if (lhs.type == .void or rhs.type == .void) return mc.fail(span, "'void' type not allowed here", .{});
        var parts: std.ArrayList(*const tir.Expr) = .empty;
        switch (lhs.kind) {
            .concat => |existing| try parts.appendSlice(mc.c.arena, existing),
            else => try parts.append(mc.c.arena, lhs),
        }
        try parts.append(mc.c.arena, rhs);
        return mc.makeExpr(span, string_type, .{ .concat = parts.items });
    }

    fn checkAssign(mc: *MethodChecker, span: ast.Span, assign: ast.Expr.Assign) Error!*const tir.Expr {
        const variable = try mc.checkVariable(assign.target);
        if (assign.op == .assign) {
            const value = try mc.checkInitializer(assign.value, variable.type);
            return mc.makeExpr(span, variable.type, .{ .assign = .{ .target = variable.target, .value = try mc.coerce(value, variable.type) } });
        }
        const value = try mc.checkExpression(assign.value);
        const op = compoundOp(assign.op);
        if (op == .add and isString(variable.type)) {
            if (value.type == .void) return mc.fail(span, "'void' type not allowed here", .{});
            return mc.makeExpr(span, variable.type, .{ .compound_assign = .{
                .target = variable.target,
                .op = op,
                .operation_type = variable.type,
                .value = value,
                .concat = true,
            } });
        }
        const boxing = try mc.boxingFor(variable.type);
        const stored_type = if (boxing) |found| found.primitive else variable.type;
        const operand = try mc.unboxed(value);
        const operation_type: Type = blk: {
            if (op.isShift()) {
                if (!stored_type.isIntegral() or !operand.type.isIntegral()) break :blk null;
                break :blk stored_type.unaryPromoted();
            }
            if (stored_type == .boolean and operand.type == .boolean and (op == .bit_and or op == .bit_or or op == .bit_xor)) break :blk .boolean;
            if (!stored_type.isNumeric() or !operand.type.isNumeric()) break :blk null;
            break :blk Type.binaryPromoted(stored_type, operand.type);
        } orelse return mc.fail(span, "bad operand types for compound assignment: {s} and {s}", .{ try mc.typeName(variable.type), try mc.typeName(value.type) });
        if (boxing != null and !operation_type.eql(stored_type)) {
            return mc.fail(span, "incompatible types: {s} cannot be converted to {s}", .{ try mc.typeName(operation_type), try mc.typeName(variable.type) });
        }
        const converted = try mc.convert(operand, if (op.isShift()) .int else operation_type);
        return mc.makeExpr(span, variable.type, .{ .compound_assign = .{
            .target = variable.target,
            .op = op,
            .operation_type = operation_type,
            .value = converted,
            .concat = false,
            .boxing = boxing,
        } });
    }

    fn checkConditional(mc: *MethodChecker, span: ast.Span, conditional: ast.Expr.Conditional, expected: ?Type) Error!*const tir.Expr {
        const condition = try mc.checkCondition(conditional.condition);
        if (mc.knownInSpecialization(condition)) |known| return mc.checkExpecting(if (known) conditional.then else conditional.otherwise, expected);
        const then_value = try mc.checkExpecting(conditional.then, expected);
        const otherwise_value = try mc.checkExpecting(conditional.otherwise, expected);
        const unbox_branches = (then_value.type.isPrimitive() and mc.c.unboxedType(otherwise_value.type) != null) or
            (otherwise_value.type.isPrimitive() and mc.c.unboxedType(then_value.type) != null);
        const then = if (unbox_branches) try mc.unboxed(then_value) else then_value;
        const otherwise = if (unbox_branches) try mc.unboxed(otherwise_value) else otherwise_value;
        const result_type: Type = blk: {
            if (then.type.eql(otherwise.type)) break :blk then.type;
            if (expected) |target| if (then.type.isReference() or otherwise.type.isReference()) {
                if (try mc.convertible(then.type, target, .loose) and try mc.convertible(otherwise.type, target, .loose)) break :blk target;
            };
            if (then.type.isNumeric() and otherwise.type.isNumeric()) break :blk conditionalNumericType(then, otherwise);
            if (try mc.boxedWithNull(then.type, otherwise.type)) |boxed| break :blk boxed;
            if (then.type == .null and otherwise.type.isReference()) break :blk otherwise.type;
            if (otherwise.type == .null and then.type.isReference()) break :blk then.type;
            if (then.type.isReference() and otherwise.type.isReference()) break :blk try mc.c.commonSupertype(then.type, otherwise.type);
            return mc.fail(span, "incompatible types in conditional: {s} and {s}", .{ try mc.typeName(then.type), try mc.typeName(otherwise.type) });
        };
        return mc.makeExpr(span, result_type, .{ .conditional = .{
            .condition = condition,
            .then = try mc.convertForInvocation(then, result_type),
            .otherwise = try mc.convertForInvocation(otherwise, result_type),
        } });
    }

    fn boxedWithNull(mc: *MethodChecker, a: Type, b: Type) Allocator.Error!?Type {
        if (a == .null and b.isPrimitive()) return mc.c.boxedType(b);
        if (b == .null and a.isPrimitive()) return mc.c.boxedType(a);
        return null;
    }

    fn checkCast(mc: *MethodChecker, span: ast.Span, cast: ast.Expr.Cast) Error!*const tir.Expr {
        if (cast.types.len != 1) return mc.fail(span, "intersection casts aren't supported yet", .{});
        const target = try mc.resolveType(cast.types[0]);
        const operand = try mc.checkExpression(cast.operand);
        if (target.isNumeric() and operand.type.isNumeric()) return mc.convert(operand, target);
        if (target == .boolean and operand.type == .boolean) return operand;
        if (target.isReference() and operand.type.isPrimitive()) return mc.coerce(try mc.box(operand), target);
        if (target.isPrimitive() and operand.type.isReference()) return mc.castToPrimitive(span, operand, target);
        if (target.isReference() and operand.type.isReference()) {
            if (try mc.c.isSubtype(operand.type, target)) return mc.create(tir.Expr{ .type = target, .span = operand.span, .kind = operand.kind });
            if (!try mc.c.castable(operand.type, target)) return mc.fail(span, "incompatible types: {s} cannot be converted to {s}", .{ try mc.typeName(operand.type), try mc.typeName(target) });
            if (hasBoundedWildcard(target) and !mc.superset()) return mc.uncheckedCast(span, operand.type, target);
            if (target == .array and target.array.* == .type_var and operand.type == .array and operand.type.array.* != .type_var) {
                return mc.fail(span, "cast from {s} to {s} always fails once {s} is known at runtime; keep an Object[] and cast each element, or use new {s}[n] in a .javai file", .{ try mc.typeName(operand.type), try mc.typeName(target), target.array.type_var.name, target.array.type_var.name });
            }
            const erased_check = mc.superset() and isParameterized(target) and !try mc.c.checkedAtRuntime(operand.type, target);
            const checked = if (erased_check) try mc.c.erasureWithWildcards(target) else target;
            if (hasTypeVars(checked) or erased_check) return mc.makeExpr(span, target, .{ .cast_runtime = .{ .operand = operand, .target = try mc.runtimeType(span, checked) } });
            return mc.makeExpr(span, target, .{ .cast = operand });
        }
        return mc.fail(span, "incompatible types: {s} cannot be converted to {s}", .{ try mc.typeName(operand.type), try mc.typeName(target) });
    }

    fn castToPrimitive(mc: *MethodChecker, span: ast.Span, operand: *const tir.Expr, target: Type) Error!*const tir.Expr {
        if (mc.c.unboxedType(operand.type) != null) return mc.coerce(operand, target);
        const boxed = (try mc.c.boxedType(target)).?;
        if (operand.type == .null or !try mc.c.castable(operand.type, boxed)) {
            return mc.fail(span, "incompatible types: {s} cannot be converted to {s}", .{ try mc.typeName(operand.type), try mc.typeName(target) });
        }
        return mc.unbox(try mc.makeExpr(span, boxed, .{ .cast = operand }));
    }

    fn checkClassLiteral(mc: *MethodChecker, span: ast.Span, syntax: ast.Type) Error!*const tir.Expr {
        const c = mc.c;
        const target = try c.resolveTypeWith(mc.class, mc.type_names, syntax, .wildcards);
        if (target.isPrimitive() or target == .void) return mc.fail(span, "primitive class literals aren't supported yet", .{});
        if (hasTypeVars(target) and !mc.superset()) return mc.fail(span, "{s}.class needs a .javai file", .{try mc.typeName(target)});
        const class_id = try c.findClassByQualifiedName("java.lang.Class") orelse return mc.fail(span, "java.lang.Class is missing", .{});
        const erased = if (hasTypeVars(target)) target else try c.erasureWithWildcards(target);
        const literal_type: Type = .{ .class = .{ .id = class_id, .args = try c.arena.dupe(Type, &.{erased}) } };
        return mc.makeExpr(span, literal_type, .{ .class_literal = try mc.runtimeType(span, erased) });
    }

    fn uncheckedCast(mc: *MethodChecker, span: ast.Span, from: Type, to: Type) Error {
        return mc.fail(span, "unchecked cast from {s} to {s} isn't allowed; the type arguments can't be verified at runtime", .{ try mc.typeName(from), try mc.typeName(to) });
    }

    fn checkArguments(mc: *MethodChecker, arguments: []const *const ast.Expr) Error![]*const tir.Expr {
        const checked = try mc.c.arena.alloc(*const tir.Expr, arguments.len);
        for (arguments, checked) |argument, *slot| slot.* = try mc.checkExpression(argument);
        return checked;
    }

    fn checkCall(mc: *MethodChecker, span: ast.Span, invocation: ast.Expr.Call, expected: ?Type) Error!*const tir.Expr {
        return mc.checkCallOn(span, invocation, null, expected);
    }

    pub fn callOnClass(mc: *MethodChecker, span: ast.Span, class: ClassId, invocation: ast.Expr.Call) Error!*const tir.Expr {
        return mc.checkCallOn(span, invocation, class, null);
    }

    fn checkCallOn(mc: *MethodChecker, span: ast.Span, invocation: ast.Expr.Call, static_class: ?ClassId, expected: ?Type) Error!*const tir.Expr {
        var receiver: ?*const tir.Expr = null;
        var receiver_type: ?Type = null;
        var class = static_class orelse mc.lexicalClass();
        var super_call = false;
        var search_enclosing = false;
        if (static_class == null) if (invocation.target) |target| {
            if (target.kind == .super) {
                if (target.kind.super != null) return mc.fail(span, "qualified super calls aren't supported yet", .{});
                receiver = try mc.thisExpr(target.span);
                const builder = mc.c.classes.items[mc.thisClass().?];
                class = builder.superclass orelse types.object_id;
                receiver_type = builder.super_type orelse Type.of(class);
                super_call = true;
            } else switch (try mc.checkOperand(target)) {
                .class => |id| class = id,
                .package => |name| return mc.fail(target.span, "cannot find symbol: {s}", .{name}),
                .known => unreachable,
                .value => |found| {
                    const boxes = mc.c.specialization != null and found.type.isPrimitive();
                    if (boxes) if (try mc.callOnPrimitive(span, found, invocation)) |direct| return direct;
                    const object = if (boxes) try mc.box(found) else found;
                    if (object.type == .array and invocation.arguments.len == 0 and std.mem.eql(u8, invocation.name.text, "clone")) return mc.cloneArray(span, object);
                    class = try mc.c.receiverClass(object.type) orelse
                        return mc.fail(target.span, "cannot call methods on {s}", .{try mc.typeName(object.type)});
                    receiver = object;
                    receiver_type = object.type;
                },
            }
        } else {
            search_enclosing = true;
        };
        const explicit = try mc.resolveTypeArguments(invocation.type_arguments);
        var lexical_depth: usize = 0;
        var candidates = try mc.collectMethods(class, invocation.name.text);
        while (candidates.len == 0 and search_enclosing) {
            class = mc.c.classes.items[class].enclosing orelse break;
            lexical_depth += 1;
            candidates = try mc.collectMethods(class, invocation.name.text);
        }
        if (candidates.len == 0 and search_enclosing) {
            var imported: std.ArrayList(tir.MethodId) = .empty;
            for (try mc.c.staticImportOwners(mc.lexicalClass(), invocation.name.text)) |owner| {
                for (try mc.collectMethods(owner, invocation.name.text)) |method_id| {
                    if (mc.c.methods.items[method_id].kind == .static) try imported.append(mc.c.arena, method_id);
                }
            }
            if (imported.items.len > 0) {
                candidates = imported.items;
                search_enclosing = false;
                class = mc.c.methods.items[imported.items[0]].owner;
            }
        }
        const scope_receiver = receiver_type orelse if (search_enclosing) try mc.c.thisType(class) else null;
        const checked = try mc.checkArgumentsFor(candidates, invocation.arguments, scope_receiver, &.{}, expected);
        const arguments = checked.arguments;
        if (arguments.len == 1 and std.mem.eql(u8, mc.c.classes.items[class].binary_name, "javai.Comptime")) {
            if (try comptime_eval.callHelper(mc, span, invocation.name.text, arguments[0])) |value| return value;
        }
        if (try mc.equalValues(span, class, invocation.name.text, arguments)) |compared| return compared;
        const chosen = try mc.selectMethod(span, candidates, arguments, .{ .receiver = scope_receiver, .explicit = explicit, .expected = expected, .pending = checked.pending }) orelse
            return mc.fail(span, "no suitable method found for {s}({s}){s}", .{ invocation.name.text, try mc.argumentTypes(arguments), try mc.c.whyMissing(class, invocation.name.text) });
        const method = mc.c.methods.items[chosen.method];
        if (method.kind != .static and receiver == null) {
            receiver = try mc.outerThis(span, class, try std.fmt.allocPrint(mc.c.arena, "method {s}", .{method.name}));
        }
        if (super_call and method.abstract) return mc.fail(span, "abstract method {s} cannot be accessed directly", .{method.name});
        const passed = try mc.passArguments(span, arguments, chosen);
        const dispatch: tir.Dispatch = if (method.kind == .static)
            .static
        else if (super_call or method.private)
            .special
        else if (mc.c.classes.items[method.owner].kind == .interface)
            .interface
        else
            .virtual;
        return mc.makeExpr(span, chosen.return_type, .{ .call = .{
            .method = chosen.method,
            .dispatch = dispatch,
            .receiver = if (method.kind == .static) null else receiver,
            .arguments = passed,
            .type_arguments = try mc.runtimeTypes(span, chosen.type_args),
            .at = invocation.name.span.start,
        } });
    }

    fn resolveTypeArguments(mc: *MethodChecker, syntax: []const ast.Type) Error![]const Type {
        const resolved = try mc.c.arena.alloc(Type, syntax.len);
        for (syntax, resolved) |argument, *slot| slot.* = try mc.c.resolveTypeArgument(mc.class, mc.type_names, argument);
        return resolved;
    }

    const CheckedArguments = struct {
        arguments: []*const tir.Expr,
        pending: []const ?*const ast.Expr,
    };

    fn checkArgumentsFor(mc: *MethodChecker, candidates: []const tir.MethodId, syntax: []const *const ast.Expr, receiver: ?Type, free_vars: []const *const TypeVar, result: ?Type) Error!CheckedArguments {
        const checked = try mc.c.arena.alloc(*const tir.Expr, syntax.len);
        const pending = try mc.c.arena.alloc(?*const ast.Expr, syntax.len);
        for (syntax, checked, pending, 0..) |argument, *slot, *deferred, index| {
            deferred.* = null;
            const expected = try mc.expectedArgument(candidates, syntax.len, index, receiver, free_vars, result);
            if (expected == null and (isFunctionalSyntax(argument) or try mc.targetTypedCall(argument) != null)) {
                deferred.* = argument;
                slot.* = try mc.create(tir.Expr{ .type = .void, .span = argument.span, .kind = .{ .constant = .null } });
                continue;
            }
            slot.* = try mc.checkExpecting(argument, expected);
        }
        return .{ .arguments = checked, .pending = pending };
    }

    fn targetTypedCall(mc: *MethodChecker, value: *const ast.Expr) Error!?ClassId {
        if (value.kind == .new) return mc.diamondClass(value.kind.new);
        if (value.kind != .call) return null;
        const call = value.kind.call;
        if (call.arguments.len > 0 or call.type_arguments.len > 0) return null;
        const owner = try mc.namedClass(call.target orelse return null) orelse return null;
        var returned: ?ClassId = null;
        for (try mc.collectMethods(owner, call.name.text)) |method_id| {
            const method = mc.c.methods.items[method_id];
            if (method.kind != .static or method.params.len != 0) continue;
            if (method.return_type != .class or !generics.mentions(method.return_type, method.type_params)) return null;
            returned = method.return_type.class.id;
        }
        return returned;
    }

    fn diamondClass(mc: *MethodChecker, new: ast.Expr.New) Allocator.Error!?ClassId {
        if (new.outer != null or new.body != null or new.arguments.len > 0 or !isDiamond(new.type)) return null;
        const mark = mc.c.diagnostics.items.len;
        const created = mc.c.resolveTypeWith(mc.class, mc.type_names, new.type, .bare) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CheckError => {
                mc.c.diagnostics.shrinkRetainingCapacity(mark);
                return null;
            },
        };
        return if (created == .class) created.class.id else null;
    }

    fn namedClass(mc: *MethodChecker, value: *const ast.Expr) Error!?ClassId {
        if (value.kind != .name and value.kind != .field) return null;
        const mark = mc.c.diagnostics.items.len;
        const operand = mc.checkOperand(value) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CheckError => {
                mc.c.diagnostics.shrinkRetainingCapacity(mark);
                return null;
            },
        };
        return if (operand == .class) operand.class else null;
    }

    fn unboundReceiver(mc: *MethodChecker, reference: ast.Expr.MethodRef, arity: usize) Error!?Type {
        if (arity == 0 or std.mem.eql(u8, reference.name.text, "new")) return null;
        const receiver: Type = switch (reference.target) {
            .type => |syntax| try mc.c.resolveTypeWith(mc.class, mc.type_names, syntax, .wildcards),
            .expr => |expr| Type.of(try mc.namedClass(expr) orelse return null),
        };
        const class = try mc.c.receiverClass(receiver) orelse return null;
        for (try mc.collectMethods(class, reference.name.text)) |method_id| {
            const method = mc.c.methods.items[method_id];
            if (method.kind != .static and method.params.len == arity - 1) return receiver;
        }
        return null;
    }

    fn expectedArgument(mc: *MethodChecker, candidates: []const tir.MethodId, count: usize, index: usize, receiver: ?Type, free_vars: []const *const TypeVar, result: ?Type) Allocator.Error!?Type {
        const c = mc.c;
        var exact: usize = 0;
        for (candidates) |method_id| exact += @intFromBool(c.methods.items[method_id].params.len == count);
        var hint: ?Type = null;
        var hints: usize = 0;
        for (candidates) |method_id| {
            const method = c.methods.items[method_id];
            const params = if (exact > 0) method.params else try c.expandVariadic(method, count) orelse continue;
            if (params.len != count) continue;
            const s = if (receiver) |known| try c.memberSubstitution(known, method.owner) else Substitution.empty;
            const declared = try c.substitute(params[index], s);
            const open = generics.mentions(declared, method.type_params) or generics.mentions(declared, free_vars);
            if (exact == 1) {
                const param = generics.lowerBound(declared);
                return if (open) mc.specializedHint(try mc.inferParameter(method, param, result)) else param;
            }
            if (open or mc.specializedHint(declared) == null) continue;
            hints += 1;
            hint = generics.lowerBound(declared);
        }
        if (hints == 1) return hint;
        if (exact > 0 or candidates.len != 1) return null;
        const method = c.methods.items[candidates[0]];
        const params = try c.expandVariadic(method, count) orelse return null;
        return mc.specializedHint(try mc.inferParameter(method, params[index], result));
    }

    fn inferParameter(mc: *MethodChecker, method: tir.Method, param: Type, result: ?Type) Allocator.Error!Type {
        const target = result orelse return param;
        if (method.return_type == .void) return param;
        var inference = try Inference.init(mc.c, method.type_params);
        try inference.constrain(method.return_type, target, .result);
        return mc.c.substitute(param, try inference.partial());
    }

    fn specializedHint(mc: *const MethodChecker, t: Type) ?Type {
        if (t != .class or hasTypeVars(t)) return null;
        return if (mc.c.classes.items[t.class.id].origin != null) t else null;
    }

    pub fn checkExpecting(mc: *MethodChecker, value: *const ast.Expr, expected: ?Type) Error!*const tir.Expr {
        return switch (value.kind) {
            .new => |new| mc.checkNew(value.span, new, expected),
            .call => |invocation| if (try comptime_eval.evaluate(mc, value) != null) mc.checkExpression(value) else mc.checkCall(value.span, invocation, expected),
            .@"comptime" => |inner| comptime_eval.checkValue(mc, value.span, inner, expected),
            .lambda, .method_ref => if (expected) |target| mc.checkFunctional(value, target, null) else mc.checkExpression(value),
            .conditional => |conditional| mc.checkConditional(value.span, conditional, expected),
            .@"switch" => |syntax| mc.checkSwitchValue(value.span, syntax, expected),
            else => mc.checkExpression(value),
        };
    }

    pub fn collectMethods(mc: *MethodChecker, class: ClassId, name: []const u8) Allocator.Error![]const tir.MethodId {
        var found: std.ArrayList(tir.MethodId) = .empty;
        try mc.collectMethodsInto(class, name, &found);
        if (mc.c.classes.items[class].kind == .interface) try mc.collectMethodsInto(types.object_id, name, &found);
        return found.items;
    }

    fn collectMethodsInto(mc: *MethodChecker, class: ClassId, name: []const u8, found: *std.ArrayList(tir.MethodId)) Allocator.Error!void {
        var current: ?ClassId = class;
        while (current) |id| : (current = mc.c.classes.items[id].superclass) {
            for (mc.c.classes.items[id].methods.items) |method_id| {
                const method = mc.c.methods.items[method_id];
                if (method.kind == .constructor or !std.mem.eql(u8, method.name, name)) continue;
                if (mc.isOverridden(found.items, method_id)) continue;
                try found.append(mc.c.arena, method_id);
            }
            if (mc.c.classes.items[id].origin) |origin| for (mc.c.classes.items[origin].methods.items) |method_id| {
                const method = mc.c.methods.items[method_id];
                if (method.kind == .static and std.mem.eql(u8, method.name, name)) try found.append(mc.c.arena, method_id);
            };
            for (mc.c.classes.items[id].interfaces.items) |iface| try mc.collectMethodsInto(iface, name, found);
        }
    }

    fn isOverridden(mc: *MethodChecker, found: []const tir.MethodId, method_id: tir.MethodId) bool {
        const method = mc.c.methods.items[method_id];
        for (found) |existing_id| {
            if (existing_id == method_id) return true;
            const existing = mc.c.methods.items[existing_id];
            if (std.mem.indexOfScalar(tir.MethodId, existing.overrides, method_id) != null) return true;
            if (sameTypes(existing.params, method.params)) return true;
        }
        return false;
    }

    const Phase = enum { strict, loose, variable };

    const CallContext = struct {
        receiver: ?Type = null,
        explicit: []const Type = &.{},
        expected: ?Type = null,
        diamond: ?ClassId = null,
        pending: []const ?*const ast.Expr = &.{},
        trusted: bool = false,
        subclassing: bool = false,

        fn hasPending(context: CallContext) bool {
            for (context.pending) |entry| if (entry != null) return true;
            return false;
        }
    };

    const Invocation = struct {
        method: tir.MethodId,
        params: []const Type,
        return_type: Type,
        class_args: []const Type = &.{},
        type_args: []const Type = &.{},
        phase: Phase = .strict,
        variadic_element: Type = .void,
    };

    fn selectMethod(mc: *MethodChecker, span: ast.Span, candidates: []const tir.MethodId, arguments: []*const tir.Expr, context: CallContext) Error!?Invocation {
        const c = mc.c;
        if (context.trusted or c.classes.items[mc.class].library) return mc.selectSpecialized(span, candidates, arguments, context);
        var visible: std.ArrayList(tir.MethodId) = .empty;
        for (candidates) |method_id| {
            const method = c.methods.items[method_id];
            const inherited = context.subclassing and method.kind == .constructor and method.access == .protected;
            if (inherited or c.canAccess(mc.class, method.owner, method.access)) try visible.append(c.arena, method_id);
        }
        if (try mc.selectSpecialized(span, visible.items, arguments, context)) |found| return found;
        if (visible.items.len == candidates.len) return null;
        const hidden = try mc.selectAmong(span, candidates, arguments, context) orelse return null;
        const method = c.methods.items[hidden.method];
        var signature: std.ArrayList(u8) = .empty;
        const shown_name = if (method.kind == .constructor) c.classes.items[method.owner].name else method.name;
        try signature.print(c.arena, "{s}(", .{shown_name});
        for (method.params, 0..) |param, index| try signature.print(c.arena, "{s}{s}", .{ if (index > 0) "," else "", try mc.typeName(param) });
        try signature.append(c.arena, ')');
        return mc.fail(span, "{s}", .{try c.accessProblem(signature.items, method.owner, method.access)});
    }

    fn selectSpecialized(mc: *MethodChecker, span: ast.Span, candidates: []const tir.MethodId, arguments: []*const tir.Expr, context: CallContext) Error!?Invocation {
        var chosen = try mc.selectForTypes(span, candidates, arguments, context) orelse return null;
        if (mc.c.probe == null and comptime_eval.hasComptimeParams(mc.c, chosen.method)) {
            chosen.method = try comptime_eval.versionFor(mc, span, chosen.method, chosen.params, arguments);
        }
        return chosen;
    }

    fn selectForTypes(mc: *MethodChecker, span: ast.Span, candidates: []const tir.MethodId, arguments: []*const tir.Expr, context: CallContext) Error!?Invocation {
        if (anyPrimitive(context.explicit) or (context.explicit.len > 0 and try mc.anyPerType(candidates))) return mc.selectExplicit(span, candidates, arguments, context);
        const chosen = try mc.selectAmong(span, candidates, arguments, context) orelse return null;
        const per_type = try comptime_eval.dependsOnType(mc.c, chosen.method);
        if (per_type and mc.deferredToCaller(chosen.type_args)) return chosen;
        if (!per_type and !anyPrimitive(chosen.type_args)) return chosen;
        const owner = mc.c.classes.items[mc.c.methods.items[chosen.method].owner];
        const known_args = if (per_type and comptime_eval.isJunit(owner.package)) try mc.erasedArgs(chosen.type_args) else chosen.type_args;
        const method_id = try mc.specializedMethod(span, chosen.method, known_args);
        const type_args: []const Type = if (per_type) &.{} else try referenceArgs(mc.c.arena, chosen.type_args);
        var retyped = context;
        retyped.explicit = type_args;
        retyped.expected = null;
        const typed = try mc.instantiate(method_id, arguments, retyped, chosen.phase, false) orelse
            try mc.instantiate(method_id, arguments, retyped, .loose, false) orelse return null;
        if (Type.eqlAll(typed.params, chosen.params) or !context.hasPending()) {
            var specialized = typed;
            specialized.method = method_id;
            specialized.type_args = type_args;
            return specialized;
        }
        return mc.instantiate(method_id, arguments, retyped, chosen.phase, true);
    }

    fn selectExplicit(mc: *MethodChecker, span: ast.Span, candidates: []const tir.MethodId, arguments: []*const tir.Expr, context: CallContext) Error!?Invocation {
        const c = mc.c;
        var specialized: std.ArrayList(tir.MethodId) = .empty;
        for (candidates) |method_id| {
            const method = c.methods.items[method_id];
            if (method.type_params.len != context.explicit.len) continue;
            if (method.params.len != arguments.len and !method.variadic) continue;
            if (try comptime_eval.dependsOnType(c, method_id) and mc.deferredToCaller(context.explicit)) return mc.selectAmong(span, &.{method_id}, arguments, context);
            try specialized.append(c.arena, try mc.specializedMethod(span, method_id, context.explicit));
        }
        var retyped = context;
        retyped.explicit = try referenceArgs(c.arena, context.explicit);
        return mc.selectAmong(span, specialized.items, arguments, retyped);
    }

    fn specializedMethod(mc: *MethodChecker, span: ast.Span, method_id: tir.MethodId, type_args: []const Type) Error!tir.MethodId {
        const c = mc.c;
        const method = c.methods.items[method_id];
        if (c.classes.items[method.owner].local) {
            return mc.fail(span, "primitive type arguments for {s} aren't supported yet; its class is local", .{method.name});
        }
        if (!try comptime_eval.dependsOnType(c, method_id)) return c.specializeMethod(method_id, try primitivePattern(c.arena, type_args));
        if (comptime_eval.isOpen(type_args)) {
            return mc.fail(span, "{s} needs to know its type at comptime, and {s} isn't known here", .{ method.name, try mc.typeName(type_args[0]) });
        }
        try comptime_eval.requireSpecializable(mc, span, method_id, type_args);
        const pattern = try c.arena.alloc(?Type, type_args.len);
        for (type_args, pattern) |arg, *slot| slot.* = arg;
        const count = c.methods.items.len;
        const specialized = try c.specializeMethod(method_id, pattern);
        if (specialized >= count) try c.call_sites.put(c.arena, specialized, try comptime_eval.callSite(mc, span));
        return specialized;
    }

    fn erasedArgs(mc: *MethodChecker, args: []const Type) Allocator.Error![]const Type {
        const erased = try mc.c.arena.alloc(Type, args.len);
        for (args, erased) |arg, *slot| slot.* = if (hasTypeVars(arg)) try mc.c.erasureWithWildcards(try mc.c.erasure(arg)) else arg;
        return erased;
    }

    fn anyPerType(mc: *MethodChecker, candidates: []const tir.MethodId) Allocator.Error!bool {
        for (candidates) |method_id| if (try comptime_eval.dependsOnType(mc.c, method_id)) return true;
        return false;
    }

    fn deferredToCaller(mc: *MethodChecker, type_args: []const Type) bool {
        const probe = mc.c.probe orelse return false;
        if (!comptime_eval.isOpen(type_args)) return false;
        probe.found = true;
        return true;
    }

    fn selectAmong(mc: *MethodChecker, span: ast.Span, candidates: []const tir.MethodId, arguments: []*const tir.Expr, context: CallContext) Error!?Invocation {
        for ([_]Phase{ .strict, .loose, .variable }) |phase| {
            var applicable: std.ArrayList(Invocation) = .empty;
            for (candidates) |method_id| {
                if (try mc.instantiate(method_id, arguments, context, phase, false)) |found| try applicable.append(mc.c.arena, found);
            }
            if (applicable.items.len == 0) continue;
            for (applicable.items) |candidate| {
                const most_specific = for (applicable.items) |other| {
                    if (other.method != candidate.method and !try mc.isMoreSpecificFor(candidate.params, other.params, context)) break false;
                } else true;
                if (!most_specific) continue;
                if (!context.hasPending()) return candidate;
                return try mc.instantiate(candidate.method, arguments, context, phase, true) orelse
                    mc.fail(span, "cannot infer the type arguments of {s}", .{mc.c.methods.items[candidate.method].name});
            }
            return mc.fail(span, "reference to {s} is ambiguous", .{mc.c.methods.items[applicable.items[0].method].name});
        }
        return null;
    }

    fn instantiate(mc: *MethodChecker, method_id: tir.MethodId, arguments: []*const tir.Expr, context: CallContext, phase: Phase, complete: bool) Error!?Invocation {
        const c = mc.c;
        const method = c.methods.items[method_id];
        const declared = if (phase == .variable) try c.expandVariadic(method, arguments.len) orelse return null else method.params;
        if (declared.len != arguments.len) return null;
        const fixed: Substitution = if (context.diamond == null and context.receiver != null and method.kind != .static)
            try c.memberSubstitution(context.receiver.?, method.owner)
        else
            .empty;
        const params = try c.substituteAll(declared, fixed);
        const return_type = try c.substitute(method.return_type, fixed);
        const class_vars: []const *const TypeVar = if (context.diamond) |id| c.classes.items[id].type_params else &.{};
        const vars = try std.mem.concat(c.arena, *const TypeVar, &.{ method.type_params, class_vars });
        var class_args: []const Type = &.{};
        const s: Substitution = if (vars.len == 0) .empty else if (context.explicit.len > 0 and class_vars.len == 0) blk: {
            if (context.explicit.len != vars.len) return null;
            break :blk .{ .vars = vars, .args = context.explicit };
        } else blk: {
            var inference = try Inference.init(c, vars);
            inference.exact = try comptime_eval.dependsOnType(c, method_id);
            for (params, arguments, 0..) |param, argument, index| {
                if (mc.pendingAt(context, index) == null) try inference.constrain(param, argument.type, .argument);
            }
            const result: Type = if (context.diamond) |id| try c.thisType(id) else return_type;
            if (context.expected) |target| if (result != .void) try inference.constrain(result, target, .result);
            if (complete) for (params, 0..) |param, index| {
                const pending = mc.pendingAt(context, index) orelse continue;
                if (!isFunctionalSyntax(pending)) continue;
                var target = generics.lowerBound(try c.substitute(param, try inference.partial()));
                var functional = try mc.functionalMethod(target) orelse continue;
                if (pending.kind == .method_ref and functional.params.len > 0 and generics.mentions(functional.params[0], vars)) {
                    if (try mc.unboundReceiver(pending.kind.method_ref, functional.params.len)) |receiver| {
                        try inference.constrain(functional.params[0], receiver, .result);
                        target = generics.lowerBound(try c.substitute(param, try inference.partial()));
                        functional = try mc.functionalMethod(target) orelse continue;
                    }
                }
                for (functional.params) |functional_param| {
                    if (generics.mentions(functional_param, vars)) return mc.fail(pending.span, "cannot infer the parameter types of this lambda; give its parameters explicit types", .{});
                }
                if (functional.return_type == .void or !generics.mentions(functional.return_type, vars)) continue;
                var returns: std.ArrayList(Type) = .empty;
                const diagnostics_mark = c.diagnostics.items.len;
                _ = mc.checkFunctional(pending, target, &returns) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.CheckError => {},
                };
                c.diagnostics.shrinkRetainingCapacity(diagnostics_mark);
                for (returns.items) |returned| try inference.constrain(functional.return_type, returned, .argument);
            };
            const solved = try inference.solve(complete or !context.hasPending()) orelse return null;
            class_args = solved[method.type_params.len..];
            break :blk .{ .vars = vars, .args = solved };
        };
        const instantiated = try c.arena.alloc(Type, params.len);
        for (params, instantiated) |param, *slot| slot.* = generics.lowerBound(try c.substitute(param, s));
        for (instantiated, arguments, 0..) |param, argument, index| {
            if (mc.pendingAt(context, index)) |pending| {
                if (!isFunctionalSyntax(pending)) {
                    const returned = (try mc.targetTypedCall(pending)).?;
                    if (param != .class or !c.implementsInterface(returned, param.class.id)) return null;
                    continue;
                }
                const functional = try mc.functionalMethod(param) orelse return null;
                if (pending.kind != .lambda) continue;
                if (lambdaArity(pending.kind.lambda) != functional.params.len) return null;
                if (!try mc.lambdaFits(pending, param, functional.return_type == .void)) return null;
                continue;
            }
            if (!try mc.convertible(argument.type, param, phase)) return null;
        }
        if (complete) for (instantiated, arguments, 0..) |param, *argument, index| {
            const pending = mc.pendingAt(context, index) orelse continue;
            argument.* = if (isFunctionalSyntax(pending)) try mc.checkFunctional(pending, param, null) else try mc.coerce(try mc.checkExpecting(pending, param), param);
        };
        return .{
            .method = method_id,
            .params = instantiated,
            .return_type = generics.upperBound(try c.substitute(return_type, s)),
            .class_args = class_args,
            .type_args = if (method.type_params.len > 0 and s.args.len >= method.type_params.len) s.args[0..method.type_params.len] else &.{},
            .phase = phase,
            .variadic_element = if (phase == .variable)
                generics.lowerBound(try c.substitute(try c.substitute(method.params[method.params.len - 1].array.*, fixed), s))
            else
                .void,
        };
    }

    fn pendingAt(mc: *const MethodChecker, context: CallContext, index: usize) ?*const ast.Expr {
        _ = mc;
        if (index >= context.pending.len) return null;
        return context.pending[index];
    }

    fn convertible(mc: *MethodChecker, from: Type, to: Type, phase: Phase) Allocator.Error!bool {
        if (try mc.c.invocationConvertible(from, to)) return true;
        if (phase == .strict) return false;
        if (from.isPrimitive() and to.isReference()) {
            const boxed = (try mc.c.boxedType(from)) orelse return false;
            return mc.c.isSubtype(boxed, to);
        }
        if (to.isPrimitive()) {
            const primitive = mc.c.unboxedType(from) orelse return false;
            return primitive.eql(to) or Type.widensTo(primitive, to);
        }
        return false;
    }

    fn isMoreSpecificFor(mc: *MethodChecker, candidate: []const Type, other: []const Type, context: CallContext) Allocator.Error!bool {
        for (candidate, other, 0..) |a, b, index| {
            if (try mc.c.invocationConvertible(a, b)) continue;
            const pending = mc.pendingAt(context, index) orelse return false;
            if (pending.kind != .lambda) return false;
            const mine = try mc.functionalMethod(a) orelse return false;
            const theirs = try mc.functionalMethod(b) orelse return false;
            if (theirs.return_type != .void or mine.return_type == .void) return false;
        }
        return true;
    }

    fn lambdaFits(mc: *MethodChecker, value: *const ast.Expr, target: Type, returns_void: bool) Allocator.Error!bool {
        switch (value.kind.lambda.body) {
            .expr => |body| {
                if (returns_void) return isStatementExpression(body);
                if (lambdaArity(value.kind.lambda) > 0 or body.kind != .call) return true;
                var returns: std.ArrayList(Type) = .empty;
                const mark = mc.c.diagnostics.items.len;
                _ = mc.checkFunctional(value, target, &returns) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.CheckError => {},
                };
                mc.c.diagnostics.shrinkRetainingCapacity(mark);
                for (returns.items) |returned| if (returned == .void) return false;
                return true;
            },
            .block => |block| {
                var shape: ReturnShape = .{};
                shape.add(block.statements);
                if (returns_void) return !shape.value;
                if (shape.empty) return false;
                if (shape.value) return true;
                const last = if (block.statements.len > 0) block.statements[block.statements.len - 1] else return false;
                return last.kind == .throw;
            },
        }
    }

    fn argumentTypes(mc: *MethodChecker, arguments: []const *const tir.Expr) Allocator.Error![]const u8 {
        var text: std.ArrayList(u8) = .empty;
        for (arguments, 0..) |argument, i| {
            if (i > 0) try text.appendSlice(mc.c.arena, ", ");
            try text.appendSlice(mc.c.arena, try mc.typeName(argument.type));
        }
        return text.items;
    }

    fn convertArguments(mc: *MethodChecker, arguments: []*const tir.Expr, params: []const Type) Error!void {
        for (arguments, params) |*argument, param| argument.* = try mc.convertForInvocation(argument.*, param);
    }

    fn passArguments(mc: *MethodChecker, span: ast.Span, arguments: []*const tir.Expr, chosen: Invocation) Error![]*const tir.Expr {
        try mc.convertArguments(arguments, chosen.params);
        if (chosen.phase != .variable) return arguments;
        const fixed_count = mc.c.methods.items[chosen.method].params.len - 1;
        const array_type = try mc.c.arrayOf(try mc.c.erasure(chosen.variadic_element), 1);
        const packed_array = try mc.makeExpr(span, array_type, .{ .array_literal = arguments[fixed_count..] });
        return std.mem.concat(mc.c.arena, *const tir.Expr, &.{ arguments[0..fixed_count], &.{packed_array} });
    }

    fn convertForInvocation(mc: *MethodChecker, value: *const tir.Expr, target: Type) Error!*const tir.Expr {
        if (value.type.isPrimitive() and target.isPrimitive()) return mc.convert(value, target);
        if (value.type.isPrimitive() and target.isReference()) return mc.box(value);
        if (target.isPrimitive() and mc.c.unboxedType(value.type) != null) return mc.convert(try mc.unbox(value), target);
        return value;
    }

    fn boxingFor(mc: *MethodChecker, boxed: Type) Error!?tir.Boxing {
        const primitive = mc.c.unboxedType(boxed) orelse return null;
        const name = try std.fmt.allocPrint(mc.c.arena, "{s}Value", .{@tagName(primitive)});
        const unbox_method = mc.c.findMethod(boxed.class.id, name, &.{}) orelse
            return mc.fail(.{ .start = 0, .end = 0 }, "{s}.{s} is missing from the class library", .{ try mc.typeName(boxed), name });
        const box_method = mc.c.findMethod(boxed.class.id, "valueOf", &.{primitive}) orelse
            return mc.fail(.{ .start = 0, .end = 0 }, "{s}.valueOf is missing from the class library", .{try mc.typeName(boxed)});
        try mc.c.reachMethodRecorded(unbox_method);
        try mc.c.reachMethodRecorded(box_method);
        return .{ .primitive = primitive, .unbox = unbox_method, .box = box_method };
    }

    fn box(mc: *MethodChecker, value: *const tir.Expr) Error!*const tir.Expr {
        const boxed = (try mc.c.boxedType(value.type)) orelse return mc.fail(value.span, "cannot box {s}", .{try mc.typeName(value.type)});
        const method_id = mc.c.findMethod(boxed.class.id, "valueOf", &.{value.type}) orelse
            return mc.fail(value.span, "{s}.valueOf is missing from the class library", .{try mc.typeName(boxed)});
        const arguments = try mc.c.arena.dupe(*const tir.Expr, &.{value});
        return mc.makeExpr(value.span, boxed, .{ .call = .{ .method = method_id, .dispatch = .static, .receiver = null, .arguments = arguments } });
    }

    fn unbox(mc: *MethodChecker, value: *const tir.Expr) Error!*const tir.Expr {
        const primitive = mc.c.unboxedType(value.type) orelse return value;
        const name = try std.fmt.allocPrint(mc.c.arena, "{s}Value", .{@tagName(primitive)});
        const method_id = mc.c.findMethod(value.type.class.id, name, &.{}) orelse
            return mc.fail(value.span, "{s}.{s} is missing from the class library", .{ try mc.typeName(value.type), name });
        return mc.makeExpr(value.span, primitive, .{ .call = .{ .method = method_id, .dispatch = .special, .receiver = value, .arguments = &.{} } });
    }

    pub fn coerce(mc: *MethodChecker, value: *const tir.Expr, target: Type) Error!*const tir.Expr {
        if (value.type.eql(target)) return value;
        if (value.type.isPrimitive() and target.isPrimitive()) {
            if (Type.widensTo(value.type, target)) return mc.convert(value, target);
            if (narrowedConstant(value, target)) |constant| return mc.makeExpr(value.span, target, .{ .constant = constant });
            return mc.fail(value.span, "incompatible types: possible lossy conversion from {s} to {s}", .{ try mc.typeName(value.type), try mc.typeName(target) });
        }
        if (value.type.isPrimitive() and target.isReference()) {
            if (mc.c.unboxedType(target)) |primitive| {
                if (!primitive.eql(value.type)) {
                    if (narrowedConstant(value, primitive)) |constant| return mc.box(try mc.makeExpr(value.span, primitive, .{ .constant = constant }));
                }
            }
            if (try mc.c.boxedType(value.type)) |boxed| {
                if (try mc.c.isSubtype(boxed, target)) return mc.box(value);
            }
        }
        if (target.isPrimitive() and mc.c.unboxedType(value.type) != null) return mc.coerce(try mc.unbox(value), target);
        if (try mc.c.isSubtype(value.type, target)) return value;
        return mc.fail(value.span, "incompatible types: {s} cannot be converted to {s}", .{ try mc.typeName(value.type), try mc.typeName(target) });
    }

    fn unboxed(mc: *MethodChecker, value: *const tir.Expr) Error!*const tir.Expr {
        return if (mc.c.unboxedType(value.type) != null) mc.unbox(value) else value;
    }

    pub fn convert(mc: *MethodChecker, value: *const tir.Expr, target: Type) Allocator.Error!*const tir.Expr {
        if (value.type.eql(target) or !value.type.isPrimitive() or !target.isPrimitive()) return value;
        if (value.kind == .constant) {
            if (foldConversion(value.kind.constant, target)) |constant| return mc.makeExpr(value.span, target, .{ .constant = constant });
        }
        return mc.makeExpr(value.span, target, .{ .convert = value });
    }
};

pub fn variableNamed(vars: []const *const TypeVar, name: []const u8) ?*const TypeVar {
    for (vars) |variable| if (std.mem.eql(u8, variable.name, name)) return variable;
    return null;
}

fn anyPrimitive(args: []const Type) bool {
    for (args) |arg| if (arg.isPrimitive()) return true;
    return false;
}

fn isPure(value: *const tir.Expr) bool {
    return switch (value.kind) {
        .constant, .local, .static_field => true,
        .field => |access| access.object.kind == .local and access.object.kind.local == 0,
        .convert => |operand| isPure(operand),
        else => false,
    };
}

fn hasBoundedWildcard(t: Type) bool {
    return switch (t) {
        .class => |class| for (class.args) |arg| {
            if (arg == .wildcard and arg.wildcard.kind != .unbounded) break true;
            if (hasBoundedWildcard(arg)) break true;
        } else false,
        .array => |element| hasBoundedWildcard(element.*),
        else => false,
    };
}

fn isGenericArrayElement(t: Type) bool {
    return switch (t) {
        .type_var => true,
        .class => |class| for (class.args) |arg| {
            if (arg != .wildcard or arg.wildcard.kind != .unbounded) break true;
        } else false,
        .array => |element| isGenericArrayElement(element.*),
        else => false,
    };
}

fn isParameterized(t: Type) bool {
    return switch (t) {
        .class => |class| class.args.len > 0,
        .array => |element| isParameterized(element.*),
        else => false,
    };
}

fn isFunctionalSyntax(value: *const ast.Expr) bool {
    return value.kind == .lambda or value.kind == .method_ref;
}

const ReturnShape = struct {
    value: bool = false,
    empty: bool = false,

    fn add(shape: *ReturnShape, statements: []const ast.Stmt) void {
        for (statements) |*statement| shape.addOne(statement);
    }

    fn addOne(shape: *ReturnShape, statement: *const ast.Stmt) void {
        switch (statement.kind) {
            .block => |block| shape.add(block.statements),
            .@"return" => |value| if (value != null) {
                shape.value = true;
            } else {
                shape.empty = true;
            },
            .@"if" => |branch| {
                shape.addOne(branch.then);
                if (branch.otherwise) |otherwise| shape.addOne(otherwise);
            },
            .@"while", .do_while => |loop| shape.addOne(loop.body),
            .@"for" => |loop| shape.addOne(loop.body),
            .for_each => |loop| shape.addOne(loop.body),
            .labeled => |labeled| shape.addOne(labeled.body),
            .@"switch" => |choice| for (choice.cases) |case| shape.add(case.body),
            .@"try" => |attempt| {
                shape.add(attempt.body.statements);
                for (attempt.catches) |handler| shape.add(handler.body.statements);
                if (attempt.finally) |finally| shape.add(finally.statements);
            },
            .synchronized => |sync| shape.add(sync.body.statements),
            .@"comptime" => |inner| shape.addOne(inner),
            else => {},
        }
    }
};

fn isStatementExpression(value: *const ast.Expr) bool {
    return switch (value.kind) {
        .call, .assign, .new => true,
        .unary => |unary| switch (unary.op) {
            .pre_increment, .pre_decrement, .post_increment, .post_decrement => true,
            else => false,
        },
        else => false,
    };
}

fn lambdaArity(lambda: ast.Expr.Lambda) usize {
    return switch (lambda.params) {
        .inferred => |names| names.len,
        .typed => |params| params.len,
    };
}

fn isObjectMethod(method: tir.Method) bool {
    if (method.params.len == 0) return std.mem.eql(u8, method.name, "toString") or std.mem.eql(u8, method.name, "hashCode");
    return method.params.len == 1 and std.mem.eql(u8, method.name, "equals") and method.params[0].isClass(types.object_id);
}

fn hasPatternLabels(switch_syntax: ast.Switch) bool {
    for (switch_syntax.cases) |case| for (case.labels) |label| {
        if (label == .pattern) return true;
    };
    return false;
}

fn isUnnamed(name: ast.Name) bool {
    return std.mem.eql(u8, name.text, "_");
}

fn hasTypeArguments(syntax: ast.Type) bool {
    return switch (syntax.kind) {
        .named => |segments| segments[segments.len - 1].arguments != null,
        .annotated => |annotated| hasTypeArguments(annotated.type.*),
        else => false,
    };
}

fn isDiamond(syntax: ast.Type) bool {
    if (syntax.kind != .named) return false;
    const segments = syntax.kind.named;
    const arguments = segments[segments.len - 1].arguments orelse return false;
    return arguments.len == 0;
}

pub fn declaresMethod(decl: *const ast.TypeDecl, name: []const u8, param_count: usize) bool {
    for (decl.members) |member| {
        if (member == .method and std.mem.eql(u8, member.method.name.text, name) and member.method.params.len == param_count) return true;
    }
    return false;
}

pub fn isVar(c: *Checker, context: ClassId, syntax: ast.Type) Allocator.Error!bool {
    return syntax.kind == .named and syntax.kind.named.len == 1 and
        std.mem.eql(u8, syntax.kind.named[0].name.text, "var") and try c.findClass(context, "var") == null;
}

fn conditionalNumericType(then: *const tir.Expr, otherwise: *const tir.Expr) Type {
    if ((then.type == .byte and otherwise.type == .short) or (then.type == .short and otherwise.type == .byte)) return .short;
    if (isSmallIntegral(then.type) and otherwise.type == .int and narrowedConstant(otherwise, then.type) != null) return then.type;
    if (isSmallIntegral(otherwise.type) and then.type == .int and narrowedConstant(then, otherwise.type) != null) return otherwise.type;
    return Type.binaryPromoted(then.type, otherwise.type);
}

fn isSmallIntegral(t: Type) bool {
    return t == .byte or t == .short or t == .char;
}

fn narrowedConstant(value: *const tir.Expr, target: Type) ?tir.Constant {
    if (value.kind != .constant) return null;
    const number: i64 = switch (value.kind.constant) {
        .int => |v| v,
        .char => |v| v,
        else => return null,
    };
    return switch (target) {
        .byte => if (std.math.cast(i8, number) != null) .{ .int = @intCast(number) } else null,
        .short => if (std.math.cast(i16, number) != null) .{ .int = @intCast(number) } else null,
        .char => if (std.math.cast(u16, number)) |v| .{ .char = v } else null,
        else => null,
    };
}

fn foldBinary(op: tir.BinaryOp, lhs: tir.Constant, rhs: tir.Constant) ?tir.Constant {
    if (lhs == .boolean and rhs == .boolean) return switch (op) {
        .equal => .{ .boolean = lhs.boolean == rhs.boolean },
        .not_equal, .bit_xor => .{ .boolean = lhs.boolean != rhs.boolean },
        .bit_and => .{ .boolean = lhs.boolean and rhs.boolean },
        .bit_or => .{ .boolean = lhs.boolean or rhs.boolean },
        else => null,
    };
    if (lhs == .int and rhs == .int) return foldIntegral(i32, op, lhs.int, rhs.int);
    if (lhs == .long and rhs == .long) return foldIntegral(i64, op, lhs.long, rhs.long);
    if (lhs == .long and rhs == .int and op.isShift()) return foldIntegral(i64, op, lhs.long, rhs.int);
    return null;
}

fn foldIntegral(comptime T: type, op: tir.BinaryOp, a: T, b: T) ?tir.Constant {
    const Shift = std.math.Log2Int(T);
    const Unsigned = @Int(.unsigned, @bitSizeOf(T));
    const value: T = switch (op) {
        .add => a +% b,
        .subtract => a -% b,
        .multiply => a *% b,
        .divide => if (b == 0) return null else if (b == -1) -%a else @divTrunc(a, b),
        .remainder => if (b == 0) return null else if (b == -1) 0 else @rem(a, b),
        .bit_and => a & b,
        .bit_or => a | b,
        .bit_xor => a ^ b,
        .shift_left => @bitCast(@as(Unsigned, @bitCast(a)) << @as(Shift, @truncate(@as(Unsigned, @bitCast(b))))),
        .shift_right => a >> @as(Shift, @truncate(@as(Unsigned, @bitCast(b)))),
        .unsigned_shift_right => @bitCast(@as(Unsigned, @bitCast(a)) >> @as(Shift, @truncate(@as(Unsigned, @bitCast(b))))),
        .equal => return .{ .boolean = a == b },
        .not_equal => return .{ .boolean = a != b },
        .less => return .{ .boolean = a < b },
        .less_equal => return .{ .boolean = a <= b },
        .greater => return .{ .boolean = a > b },
        .greater_equal => return .{ .boolean = a >= b },
    };
    return if (T == i32) .{ .int = value } else .{ .long = value };
}

fn appendConstantText(arena: Allocator, units: *std.ArrayList(u16), constant: tir.Constant) Allocator.Error!void {
    var buffer: [32]u8 = undefined;
    const ascii: []const u8 = switch (constant) {
        .string => |text| return units.appendSlice(arena, text),
        .char => |unit| return units.append(arena, unit),
        .boolean => |v| if (v) "true" else "false",
        .int => |v| std.fmt.bufPrint(&buffer, "{d}", .{v}) catch unreachable,
        .long => |v| std.fmt.bufPrint(&buffer, "{d}", .{v}) catch unreachable,
        .null => "null",
        .float, .double => return error.OutOfMemory,
    };
    for (ascii) |byte| try units.append(arena, byte);
}

fn foldConversion(constant: tir.Constant, target: Type) ?tir.Constant {
    const wide: i64 = switch (constant) {
        .int => |v| v,
        .char => |v| v,
        .long => |v| v,
        else => return if (target == .int and constant == .int) constant else null,
    };
    return switch (target) {
        .long => .{ .long = wide },
        .float => .{ .float = @floatFromInt(wide) },
        .double => .{ .double = @floatFromInt(wide) },
        .int => if (constant == .long) null else .{ .int = @intCast(wide) },
        .char => if (constant == .char) constant else null,
        else => null,
    };
}

fn binaryOp(op: ast.Expr.BinaryOp) tir.BinaryOp {
    return switch (op) {
        .add => .add,
        .subtract => .subtract,
        .multiply => .multiply,
        .divide => .divide,
        .remainder => .remainder,
        .bit_and => .bit_and,
        .bit_or => .bit_or,
        .bit_xor => .bit_xor,
        .shift_left => .shift_left,
        .shift_right => .shift_right,
        .unsigned_shift_right => .unsigned_shift_right,
        .equal => .equal,
        .not_equal => .not_equal,
        .less => .less,
        .less_equal => .less_equal,
        .greater => .greater,
        .greater_equal => .greater_equal,
        .logical_and, .logical_or => unreachable,
    };
}

fn compoundOp(op: ast.Expr.AssignOp) tir.BinaryOp {
    return switch (op) {
        .add => .add,
        .subtract => .subtract,
        .multiply => .multiply,
        .divide => .divide,
        .remainder => .remainder,
        .bit_and => .bit_and,
        .bit_or => .bit_or,
        .bit_xor => .bit_xor,
        .shift_left => .shift_left,
        .shift_right => .shift_right,
        .unsigned_shift_right => .unsigned_shift_right,
        .assign => unreachable,
    };
}
