const std = @import("std");
const ast = @import("../syntax/ast.zig");
const builtins = @import("../builtins.zig");
const literals = @import("literals.zig");
const tir = @import("tir.zig");
const types = @import("types.zig");

const Allocator = std.mem.Allocator;
const Type = types.Type;
const ClassId = types.ClassId;

pub const Diagnostic = struct {
    path: []const u8,
    message: []const u8,
    span: ast.Span,
};

pub const Source = struct {
    path: []const u8,
    unit: ast.CompilationUnit,
};

pub const Result = struct {
    program: tir.Program,
    main: ?tir.MethodId,
    diagnostics: []const Diagnostic,
};

pub fn check(arena: Allocator, sources: []const Source) Allocator.Error!Result {
    var checker: Checker = .{ .arena = arena };
    try checker.registerBuiltins();
    for (sources) |source| try checker.declareSource(source);
    for (0..checker.classes.items.len) |id| try checker.declareMembers(@intCast(id));
    for (0..checker.classes.items.len) |id| try checker.checkClass(@intCast(id));

    const classes = try arena.alloc(tir.Class, checker.classes.items.len);
    for (checker.classes.items, classes) |builder, *class| class.* = .{
        .name = builder.name,
        .package = builder.package,
        .superclass = builder.superclass,
        .source_path = builder.source_path,
        .methods = builder.methods.items,
        .fields = builder.fields.items,
        .static_init = builder.static_init,
    };
    return .{
        .program = .{ .classes = classes, .methods = checker.methods.items, .fields = checker.fields.items },
        .main = checker.findMain(),
        .diagnostics = checker.diagnostics.items,
    };
}

const Error = error{ CheckError, OutOfMemory };

const ClassBuilder = struct {
    name: []const u8,
    package: []const u8,
    superclass: ?ClassId,
    source_path: ?[]const u8,
    members: []const ast.Member,
    implicit: bool,
    methods: std.ArrayList(tir.MethodId) = .empty,
    fields: std.ArrayList(tir.FieldId) = .empty,
    static_init: ?tir.MethodId = null,
};

const Checker = struct {
    arena: Allocator,
    diagnostics: std.ArrayList(Diagnostic) = .empty,
    classes: std.ArrayList(ClassBuilder) = .empty,
    methods: std.ArrayList(tir.Method) = .empty,
    method_decls: std.ArrayList(?*const ast.Method) = .empty,
    fields: std.ArrayList(tir.Field) = .empty,
    field_inits: std.ArrayList(?*const ast.Expr) = .empty,
    field_members: std.ArrayList(?usize) = .empty,

    fn note(c: *Checker, path: []const u8, span: ast.Span, comptime format: []const u8, args: anytype) Allocator.Error!void {
        const message = try std.fmt.allocPrint(c.arena, format, args);
        try c.diagnostics.append(c.arena, .{ .path = path, .message = message, .span = span });
    }

    fn typeName(c: *Checker, t: Type) Allocator.Error![]const u8 {
        return switch (t) {
            .class => |id| c.classes.items[id].name,
            .array => |element| std.fmt.allocPrint(c.arena, "{s}[]", .{try c.typeName(element.*)}),
            .null => "<null>",
            else => @tagName(t),
        };
    }

    fn registerBuiltins(c: *Checker) Allocator.Error!void {
        for (builtins.classes, 0..) |class, index| {
            const id: ClassId = @intCast(index);
            try c.classes.append(c.arena, .{
                .name = class.name,
                .package = class.package,
                .superclass = if (class.has_superclass) builtins.object_id else null,
                .source_path = null,
                .members = &.{},
                .implicit = false,
            });
            for (class.methods) |method| {
                const params = try c.arena.alloc(Type, method.params.len);
                for (method.params, params) |kind, *param| param.* = kindType(kind);
                try c.addMethod(id, .{
                    .name = method.name,
                    .owner = id,
                    .static = method.static,
                    .params = params,
                    .return_type = kindType(method.returns),
                    .body = .{ .native = method.native },
                    .span = .{ .start = 0, .end = 0 },
                }, null);
            }
            for (class.fields) |field| {
                try c.addField(id, .{
                    .name = field.name,
                    .owner = id,
                    .type = kindType(field.type),
                    .builtin_value = field.value,
                    .span = .{ .start = 0, .end = 0 },
                }, null, null);
            }
        }
    }

    fn addMethod(c: *Checker, owner: ClassId, method: tir.Method, decl: ?*const ast.Method) Allocator.Error!void {
        const id: tir.MethodId = @intCast(c.methods.items.len);
        try c.methods.append(c.arena, method);
        try c.method_decls.append(c.arena, decl);
        try c.classes.items[owner].methods.append(c.arena, id);
    }

    fn addField(c: *Checker, owner: ClassId, field: tir.Field, init: ?*const ast.Expr, member_index: ?usize) Allocator.Error!void {
        const id: tir.FieldId = @intCast(c.fields.items.len);
        try c.fields.append(c.arena, field);
        try c.field_inits.append(c.arena, init);
        try c.field_members.append(c.arena, member_index);
        try c.classes.items[owner].fields.append(c.arena, id);
    }

    fn declareSource(c: *Checker, source: Source) Allocator.Error!void {
        const package = if (source.unit.package) |declared| try joinNames(c.arena, declared.name.parts) else "";
        var implicit_members: std.ArrayList(ast.Member) = .empty;
        for (source.unit.members) |member| switch (member) {
            .type => |decl| try c.declareType(decl, source.path, package),
            else => try implicit_members.append(c.arena, member),
        };
        if (implicit_members.items.len == 0) return;
        try c.classes.append(c.arena, .{
            .name = std.fs.path.stem(source.path),
            .package = package,
            .superclass = builtins.object_id,
            .source_path = source.path,
            .members = implicit_members.items,
            .implicit = true,
        });
    }

    fn declareType(c: *Checker, decl: *const ast.TypeDecl, path: []const u8, package: []const u8) Allocator.Error!void {
        if (decl.kind != .class) {
            return c.note(path, decl.name.span, "{s} declarations aren't supported yet", .{@tagName(decl.kind)});
        }
        if (decl.extends.len > 0 or decl.implements.len > 0 or decl.type_params.len > 0) {
            try c.note(path, decl.name.span, "inheritance and generics aren't supported yet", .{});
        }
        try c.classes.append(c.arena, .{
            .name = decl.name.text,
            .package = package,
            .superclass = builtins.object_id,
            .source_path = path,
            .members = decl.members,
            .implicit = false,
        });
    }

    fn declareMembers(c: *Checker, id: ClassId) Allocator.Error!void {
        const builder = c.classes.items[id];
        const path = builder.source_path orelse return;
        for (builder.members, 0..) |*member, member_index| switch (member.*) {
            .field => |field| {
                if (!field.modifiers.flags.static and !builder.implicit) {
                    try c.note(path, field.span, "instance fields aren't supported yet", .{});
                    continue;
                }
                const base = c.resolveType(path, field.type) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.CheckError => continue,
                };
                for (field.declarators) |declarator| {
                    try c.addField(id, .{
                        .name = declarator.name.text,
                        .owner = id,
                        .type = try c.arrayOf(base, declarator.dims),
                        .builtin_value = null,
                        .span = declarator.name.span,
                    }, declarator.init, member_index);
                }
            },
            .method => |*method| try c.declareMethod(id, path, method, builder.implicit),
            .constructor => |constructor| try c.note(path, constructor.span, "constructors aren't supported yet", .{}),
            .initializer => |initializer| if (!initializer.static) {
                try c.note(path, initializer.body.span, "instance initializers aren't supported yet", .{});
            },
            .type => |decl| try c.note(path, decl.name.span, "nested classes aren't supported yet", .{}),
        };
    }

    fn declareMethod(c: *Checker, owner: ClassId, path: []const u8, method: *const ast.Method, implicit: bool) Allocator.Error!void {
        if (!method.modifiers.flags.static and !implicit) {
            return c.note(path, method.name.span, "instance methods aren't supported yet", .{});
        }
        if (method.type_params.len > 0) return c.note(path, method.name.span, "generic methods aren't supported yet", .{});
        const params = try c.arena.alloc(Type, method.params.len);
        for (method.params, params) |param, *param_type| {
            if (param.variadic) return c.note(path, param.name.span, "varargs aren't supported yet", .{});
            param_type.* = c.resolveType(path, param.type) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.CheckError => return,
            };
        }
        const return_type = c.resolveType(path, method.return_type) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CheckError => return,
        };
        try c.addMethod(owner, .{
            .name = method.name.text,
            .owner = owner,
            .static = true,
            .params = params,
            .return_type = return_type,
            .body = .unchecked,
            .span = method.span,
        }, method);
    }

    fn arrayOf(c: *Checker, base: Type, dims: u32) Allocator.Error!Type {
        var result = base;
        for (0..dims) |_| {
            const element = try c.arena.create(Type);
            element.* = result;
            result = .{ .array = element };
        }
        return result;
    }

    fn resolveType(c: *Checker, path: []const u8, syntax: ast.Type) Error!Type {
        switch (syntax.kind) {
            .primitive => |primitive| return switch (primitive) {
                inline else => |tag| @unionInit(Type, @tagName(tag), {}),
            },
            .array => |element| return c.arrayOf(try c.resolveType(path, element.*), 1),
            .annotated => |annotated| return c.resolveType(path, annotated.type.*),
            .wildcard => {
                try c.note(path, syntax.span, "wildcards aren't supported yet", .{});
                return error.CheckError;
            },
            .named => |segments| {
                for (segments) |segment| if (segment.arguments != null) {
                    try c.note(path, syntax.span, "generic types aren't supported yet", .{});
                    return error.CheckError;
                };
                const id = try c.findClassBySegments(segments) orelse {
                    try c.note(path, syntax.span, "cannot find class {s}", .{try segmentsText(c.arena, segments)});
                    return error.CheckError;
                };
                return .{ .class = id };
            },
        }
    }

    fn findClassBySegments(c: *Checker, segments: []const ast.Type.Segment) Allocator.Error!?ClassId {
        if (segments.len == 1) return c.findClassBySimpleName(segments[0].name.text);
        return c.findClassByQualifiedName(try segmentsText(c.arena, segments));
    }

    fn findClassBySimpleName(c: *Checker, name: []const u8) ?ClassId {
        for (c.classes.items, 0..) |class, id| {
            const visible = class.source_path != null or std.mem.eql(u8, class.package, "java.lang");
            if (visible and std.mem.eql(u8, class.name, name)) return @intCast(id);
        }
        return null;
    }

    fn findClassByQualifiedName(c: *Checker, qualified: []const u8) ?ClassId {
        for (c.classes.items, 0..) |class, id| {
            const split = std.mem.lastIndexOfScalar(u8, qualified, '.') orelse continue;
            if (std.mem.eql(u8, class.package, qualified[0..split]) and std.mem.eql(u8, class.name, qualified[split + 1 ..])) {
                return @intCast(id);
            }
        }
        return null;
    }

    fn isSubclass(c: *const Checker, from: ClassId, to: ClassId) bool {
        var current: ?ClassId = from;
        while (current) |id| : (current = c.classes.items[id].superclass) {
            if (id == to) return true;
        }
        return false;
    }

    fn isSubtype(c: *const Checker, from: Type, to: Type) bool {
        if (from.eql(to)) return true;
        return switch (from) {
            .null => to.isReference(),
            .class => |id| to == .class and c.isSubclass(id, to.class),
            .array => to == .class and to.class == builtins.object_id,
            else => false,
        };
    }

    fn invocationConvertible(c: *const Checker, from: Type, to: Type) bool {
        return from.eql(to) or Type.widensTo(from, to) or c.isSubtype(from, to);
    }

    fn checkClass(c: *Checker, id: ClassId) Allocator.Error!void {
        const builder = c.classes.items[id];
        const path = builder.source_path orelse return;
        for (builder.methods.items) |method_id| {
            const decl = c.method_decls.items[method_id] orelse continue;
            const body = decl.body orelse {
                try c.note(path, decl.name.span, "methods without bodies aren't supported yet", .{});
                continue;
            };
            var mc = MethodChecker.start(c, id, path, c.methods.items[method_id].return_type);
            for (decl.params, c.methods.items[method_id].params) |param, param_type| {
                _ = try mc.declareLocal(param.name.text, param_type);
            }
            const param_count: u32 = @intCast(mc.locals.items.len);
            const statements = try mc.checkStatements(body.statements);
            c.methods.items[method_id].body = .{ .code = mc.finish(param_count, statements) };
        }
        try c.checkStaticInit(id, path);
    }

    fn checkStaticInit(c: *Checker, id: ClassId, path: []const u8) Allocator.Error!void {
        const builder = c.classes.items[id];
        var mc = MethodChecker.start(c, id, path, .void);
        var statements: std.ArrayList(tir.Stmt) = .empty;
        for (builder.members, 0..) |member, member_index| switch (member) {
            .field => {
                for (builder.fields.items) |field_id| {
                    if (c.field_members.items[field_id] != member_index) continue;
                    const init = c.field_inits.items[field_id] orelse continue;
                    const assignment = mc.checkFieldInit(field_id, init) catch |err| switch (err) {
                        error.OutOfMemory => return error.OutOfMemory,
                        error.CheckError => continue,
                    };
                    try statements.append(c.arena, .{ .expr = assignment });
                }
            },
            .initializer => |initializer| if (initializer.static) {
                try statements.append(c.arena, .{ .block = try mc.checkStatements(initializer.body.statements) });
            },
            else => {},
        };
        if (statements.items.len == 0) return;
        const method_id: tir.MethodId = @intCast(c.methods.items.len);
        try c.addMethod(id, .{
            .name = "<clinit>",
            .owner = id,
            .static = true,
            .params = &.{},
            .return_type = .void,
            .body = .{ .code = mc.finish(0, statements.items) },
            .span = .{ .start = 0, .end = 0 },
        }, null);
        c.classes.items[id].static_init = method_id;
    }

    fn findMain(c: *const Checker) ?tir.MethodId {
        for (c.classes.items) |class| {
            if (class.source_path == null) continue;
            for (class.methods.items) |method_id| {
                const method = c.methods.items[method_id];
                if (!std.mem.eql(u8, method.name, "main") or method.return_type != .void) continue;
                const takes_args = method.params.len == 1 and method.params[0] == .array and
                    method.params[0].array.eql(.{ .class = builtins.string_id });
                if (method.params.len == 0 or takes_args) return method_id;
            }
        }
        return null;
    }
};

fn kindType(kind: builtins.Kind) Type {
    return switch (kind) {
        .void => .void,
        .boolean => .boolean,
        .char => .char,
        .int => .int,
        .long => .long,
        .float => .float,
        .double => .double,
        .string => .{ .class = builtins.string_id },
        .object => .{ .class = builtins.object_id },
        .print_stream => .{ .class = builtins.print_stream_id },
    };
}

fn joinNames(arena: Allocator, parts: []const ast.Name) Allocator.Error![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    for (parts, 0..) |part, i| {
        if (i > 0) try text.append(arena, '.');
        try text.appendSlice(arena, part.text);
    }
    return text.items;
}

fn segmentsText(arena: Allocator, segments: []const ast.Type.Segment) Allocator.Error![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    for (segments, 0..) |segment, i| {
        if (i > 0) try text.append(arena, '.');
        try text.appendSlice(arena, segment.name.text);
    }
    return text.items;
}

const Operand = union(enum) {
    value: *const tir.Expr,
    class: ClassId,
    package: []const u8,
};

const Binding = struct {
    name: []const u8,
    local: tir.LocalId,
};

const Jump = struct {
    label: ?[]const u8,
    target: tir.TargetId,
    loop: bool,
};

const VariableTarget = struct {
    target: tir.Target,
    type: Type,
};

const MethodChecker = struct {
    c: *Checker,
    class: ClassId,
    path: []const u8,
    return_type: Type,
    locals: std.ArrayList(tir.Local) = .empty,
    scope: std.ArrayList(Binding) = .empty,
    jumps: std.ArrayList(Jump) = .empty,
    target_count: u32 = 0,

    fn start(c: *Checker, class: ClassId, path: []const u8, return_type: Type) MethodChecker {
        return .{ .c = c, .class = class, .path = path, .return_type = return_type };
    }

    fn finish(mc: *MethodChecker, param_count: u32, statements: []const tir.Stmt) tir.Code {
        return .{
            .locals = mc.locals.items,
            .param_count = param_count,
            .statements = statements,
            .target_count = mc.target_count,
        };
    }

    fn fail(mc: *MethodChecker, span: ast.Span, comptime format: []const u8, args: anytype) Error {
        try mc.c.note(mc.path, span, format, args);
        return error.CheckError;
    }

    fn create(mc: *MethodChecker, value: anytype) Allocator.Error!*const @TypeOf(value) {
        const pointer = try mc.c.arena.create(@TypeOf(value));
        pointer.* = value;
        return pointer;
    }

    fn makeExpr(mc: *MethodChecker, span: ast.Span, t: Type, kind: tir.Expr.Kind) Allocator.Error!*const tir.Expr {
        return mc.create(tir.Expr{ .type = t, .span = span, .kind = kind });
    }

    fn makeConstant(mc: *MethodChecker, span: ast.Span, constant: tir.Constant) Allocator.Error!*const tir.Expr {
        const t: Type = switch (constant) {
            .boolean => .boolean,
            .char => .char,
            .int => .int,
            .long => .long,
            .float => .float,
            .double => .double,
            .string => .{ .class = builtins.string_id },
            .null => .null,
        };
        return mc.makeExpr(span, t, .{ .constant = constant });
    }

    fn typeName(mc: *MethodChecker, t: Type) Allocator.Error![]const u8 {
        return mc.c.typeName(t);
    }

    fn declareLocal(mc: *MethodChecker, name: []const u8, t: Type) Allocator.Error!tir.LocalId {
        const id: tir.LocalId = @intCast(mc.locals.items.len);
        try mc.locals.append(mc.c.arena, .{ .name = name, .type = t });
        try mc.scope.append(mc.c.arena, .{ .name = name, .local = id });
        return id;
    }

    fn newTarget(mc: *MethodChecker) tir.TargetId {
        defer mc.target_count += 1;
        return mc.target_count;
    }

    fn checkStatements(mc: *MethodChecker, statements: []const ast.Stmt) Allocator.Error![]const tir.Stmt {
        const scope_mark = mc.scope.items.len;
        defer mc.scope.shrinkRetainingCapacity(scope_mark);
        var checked: std.ArrayList(tir.Stmt) = .empty;
        for (statements) |*statement| {
            if (mc.checkStatement(statement)) |result| {
                try checked.append(mc.c.arena, result);
            } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.CheckError => {},
            }
        }
        return checked.items;
    }

    fn checkNestedStatement(mc: *MethodChecker, statement: *const ast.Stmt) Error!*const tir.Stmt {
        const scope_mark = mc.scope.items.len;
        defer mc.scope.shrinkRetainingCapacity(scope_mark);
        return mc.create(try mc.checkStatement(statement));
    }

    fn checkStatement(mc: *MethodChecker, statement: *const ast.Stmt) Error!tir.Stmt {
        switch (statement.kind) {
            .block => |block| return .{ .block = try mc.checkStatements(block.statements) },
            .local => |local| return .{ .block = try mc.checkLocal(local) },
            .expr => |value| return .{ .expr = try mc.checkExpression(value) },
            .@"if" => |branch| return .{ .@"if" = .{
                .condition = try mc.checkCondition(branch.condition),
                .then = try mc.checkNestedStatement(branch.then),
                .otherwise = if (branch.otherwise) |otherwise| try mc.checkNestedStatement(otherwise) else null,
            } },
            .@"while", .do_while, .@"for" => return mc.checkLoop(statement, null),
            .labeled => |labeled| return mc.checkLabeled(labeled),
            .@"break" => |label| return .{ .@"break" = try mc.findJump(statement.span, label, false) },
            .@"continue" => |label| return .{ .@"continue" = try mc.findJump(statement.span, label, true) },
            .@"return" => |value| return .{ .@"return" = try mc.checkReturn(statement.span, value) },
            .empty, .assert => return .{ .block = &.{} },
            .invalid => return error.CheckError,
            .for_each => return mc.fail(statement.span, "for-each loops aren't supported yet", .{}),
            .@"switch" => return mc.fail(statement.span, "switch isn't supported yet", .{}),
            .@"try" => return mc.fail(statement.span, "try isn't supported yet", .{}),
            .throw => return mc.fail(statement.span, "throw isn't supported yet", .{}),
            .yield => return mc.fail(statement.span, "yield isn't supported yet", .{}),
            .synchronized => return mc.fail(statement.span, "synchronized isn't supported yet", .{}),
            .local_type => return mc.fail(statement.span, "local classes aren't supported yet", .{}),
        }
    }

    fn checkLocal(mc: *MethodChecker, local: ast.Local) Error![]const tir.Stmt {
        const inferred = local.type.kind == .named and local.type.kind.named.len == 1 and
            std.mem.eql(u8, local.type.kind.named[0].name.text, "var") and mc.c.findClassBySimpleName("var") == null;
        const base: ?Type = if (inferred) null else try mc.c.resolveType(mc.path, local.type);
        var inits: std.ArrayList(tir.Stmt) = .empty;
        for (local.declarators) |declarator| {
            const value: ?*const tir.Expr = if (declarator.init) |init| try mc.checkExpression(init) else null;
            const local_type = if (base) |declared| try mc.c.arrayOf(declared, declarator.dims) else blk: {
                const initial = value orelse return mc.fail(declarator.name.span, "'var' needs an initializer", .{});
                if (initial.type == .null or initial.type == .void) {
                    return mc.fail(declarator.name.span, "cannot infer a type for '{s}'", .{declarator.name.text});
                }
                break :blk initial.type;
            };
            const converted: ?*const tir.Expr = if (value) |initial| try mc.coerce(initial, local_type) else null;
            const id = try mc.declareLocal(declarator.name.text, local_type);
            try inits.append(mc.c.arena, .{ .local = .{ .local = id, .value = converted } });
        }
        return inits.items;
    }

    fn checkCondition(mc: *MethodChecker, condition: *const ast.Expr) Error!*const tir.Expr {
        const value = try mc.checkExpression(condition);
        if (value.type != .boolean) {
            return mc.fail(condition.span, "incompatible types: {s} cannot be converted to boolean", .{try mc.typeName(value.type)});
        }
        return value;
    }

    fn checkLabeled(mc: *MethodChecker, labeled: ast.Labeled) Error!tir.Stmt {
        switch (labeled.body.kind) {
            .@"while", .do_while, .@"for" => return mc.checkLoop(labeled.body, labeled.label.text),
            else => {},
        }
        const target = mc.newTarget();
        try mc.jumps.append(mc.c.arena, .{ .label = labeled.label.text, .target = target, .loop = false });
        defer _ = mc.jumps.pop();
        return .{ .labeled = .{ .target = target, .body = try mc.checkNestedStatement(labeled.body) } };
    }

    fn checkLoop(mc: *MethodChecker, statement: *const ast.Stmt, label: ?[]const u8) Error!tir.Stmt {
        const scope_mark = mc.scope.items.len;
        defer mc.scope.shrinkRetainingCapacity(scope_mark);
        const target = mc.newTarget();
        try mc.jumps.append(mc.c.arena, .{ .label = label, .target = target, .loop = true });
        defer _ = mc.jumps.pop();
        switch (statement.kind) {
            .@"while" => |loop| return .{ .loop = .{
                .target = target,
                .test_first = true,
                .init = &.{},
                .condition = try mc.checkCondition(loop.condition),
                .update = &.{},
                .body = try mc.checkNestedStatement(loop.body),
            } },
            .do_while => |loop| return .{ .loop = .{
                .target = target,
                .test_first = false,
                .init = &.{},
                .condition = try mc.checkCondition(loop.condition),
                .update = &.{},
                .body = try mc.checkNestedStatement(loop.body),
            } },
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
            else => unreachable,
        }
    }

    fn findJump(mc: *MethodChecker, span: ast.Span, label: ?ast.Name, is_continue: bool) Error!tir.TargetId {
        var index = mc.jumps.items.len;
        while (index > 0) {
            index -= 1;
            const jump = mc.jumps.items[index];
            if (label) |wanted| {
                if (jump.label == null or !std.mem.eql(u8, jump.label.?, wanted.text)) continue;
                if (is_continue and !jump.loop) return mc.fail(span, "not a loop label: {s}", .{wanted.text});
                return jump.target;
            }
            if (jump.loop) return jump.target;
        }
        if (label) |wanted| return mc.fail(span, "undefined label: {s}", .{wanted.text});
        return mc.fail(span, "{s} outside of loop", .{if (is_continue) "continue" else "break"});
    }

    fn checkReturn(mc: *MethodChecker, span: ast.Span, value: ?*const ast.Expr) Error!?*const tir.Expr {
        const returned = value orelse {
            if (mc.return_type != .void) return mc.fail(span, "missing return value", .{});
            return null;
        };
        if (mc.return_type == .void) return mc.fail(returned.span, "unexpected return value", .{});
        return try mc.coerce(try mc.checkExpression(returned), mc.return_type);
    }

    fn checkFieldInit(mc: *MethodChecker, field_id: tir.FieldId, init: *const ast.Expr) Error!*const tir.Expr {
        const field = mc.c.fields.items[field_id];
        const value = try mc.coerce(try mc.checkExpression(init), field.type);
        return mc.makeExpr(init.span, field.type, .{ .assign = .{ .target = .{ .static_field = field_id }, .value = value } });
    }

    fn checkExpression(mc: *MethodChecker, value: *const ast.Expr) Error!*const tir.Expr {
        return switch (try mc.checkOperand(value)) {
            .value => |checked| checked,
            .class => |id| mc.fail(value.span, "expected a value, found class {s}", .{mc.c.classes.items[id].name}),
            .package => |name| mc.fail(value.span, "cannot find symbol: {s}", .{name}),
        };
    }

    fn checkOperand(mc: *MethodChecker, value: *const ast.Expr) Error!Operand {
        switch (value.kind) {
            .name => |name| return mc.resolveSimpleName(value.span, name.text),
            .field => |access| return mc.resolveMember(value.span, try mc.checkOperand(access.target), access.name.text),
            else => return .{ .value = try mc.checkValue(value) },
        }
    }

    fn resolveSimpleName(mc: *MethodChecker, span: ast.Span, name: []const u8) Error!Operand {
        var index = mc.scope.items.len;
        while (index > 0) {
            index -= 1;
            const binding = mc.scope.items[index];
            if (std.mem.eql(u8, binding.name, name)) {
                return .{ .value = try mc.makeExpr(span, mc.locals.items[binding.local].type, .{ .local = binding.local }) };
            }
        }
        if (mc.findStaticField(mc.class, name)) |field_id| {
            return .{ .value = try mc.makeExpr(span, mc.c.fields.items[field_id].type, .{ .static_field = field_id }) };
        }
        if (mc.c.findClassBySimpleName(name)) |id| return .{ .class = id };
        return .{ .package = name };
    }

    fn resolveMember(mc: *MethodChecker, span: ast.Span, target: Operand, name: []const u8) Error!Operand {
        switch (target) {
            .class => |id| {
                const field_id = mc.findStaticField(id, name) orelse
                    return mc.fail(span, "cannot find symbol: {s}.{s}", .{ mc.c.classes.items[id].name, name });
                return .{ .value = try mc.makeExpr(span, mc.c.fields.items[field_id].type, .{ .static_field = field_id }) };
            },
            .package => |package| {
                const qualified = try std.fmt.allocPrint(mc.c.arena, "{s}.{s}", .{ package, name });
                if (mc.c.findClassByQualifiedName(qualified)) |id| return .{ .class = id };
                return .{ .package = qualified };
            },
            .value => |object| return mc.fail(span, "field access on {s} isn't supported yet", .{try mc.typeName(object.type)}),
        }
    }

    fn findStaticField(mc: *MethodChecker, class: ClassId, name: []const u8) ?tir.FieldId {
        var current: ?ClassId = class;
        while (current) |id| : (current = mc.c.classes.items[id].superclass) {
            for (mc.c.classes.items[id].fields.items) |field_id| {
                if (std.mem.eql(u8, mc.c.fields.items[field_id].name, name)) return field_id;
            }
        }
        return null;
    }

    fn checkValue(mc: *MethodChecker, value: *const ast.Expr) Error!*const tir.Expr {
        const span = value.span;
        switch (value.kind) {
            .literal => |literal| return mc.checkLiteral(span, literal),
            .call => |invocation| return mc.checkCall(span, invocation),
            .unary => |unary| return mc.checkUnary(span, unary),
            .binary => |binary| return mc.checkBinary(span, binary.op, try mc.checkExpression(binary.lhs), try mc.checkExpression(binary.rhs)),
            .assign => |assign| return mc.checkAssign(span, assign),
            .conditional => |conditional| return mc.checkConditional(span, conditional),
            .cast => |cast| return mc.checkCast(span, cast),
            .name, .field => unreachable,
            else => return mc.fail(span, "{s} expressions aren't supported yet", .{@tagName(value.kind)}),
        }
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
                if (!variable.type.isNumeric()) return mc.fail(span, "bad operand type {s} for {s}", .{ try mc.typeName(variable.type), @tagName(unary.op) });
                const delta: i8 = if (unary.op == .pre_increment or unary.op == .post_increment) 1 else -1;
                const prefix = unary.op == .pre_increment or unary.op == .pre_decrement;
                return mc.makeExpr(span, variable.type, .{ .increment = .{ .target = variable.target, .delta = delta, .prefix = prefix } });
            },
            .negate => if (try mc.negatedLiteral(span, unary.operand)) |folded| return folded,
            else => {},
        }
        const operand = try mc.checkExpression(unary.operand);
        switch (unary.op) {
            .not => {
                if (operand.type != .boolean) return mc.fail(span, "bad operand type {s} for '!'", .{try mc.typeName(operand.type)});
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
        const checked = try mc.checkExpression(value);
        return switch (checked.kind) {
            .local => |id| .{ .target = .{ .local = id }, .type = checked.type },
            .static_field => |id| .{ .target = .{ .static_field = id }, .type = checked.type },
            else => mc.fail(value.span, "unexpected type: required variable, found value", .{}),
        };
    }

    fn isString(t: Type) bool {
        return t == .class and t.class == builtins.string_id;
    }

    fn checkBinary(mc: *MethodChecker, span: ast.Span, op: ast.Expr.BinaryOp, lhs: *const tir.Expr, rhs: *const tir.Expr) Error!*const tir.Expr {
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
            const comparable = mc.c.isSubtype(lhs.type, rhs.type) or mc.c.isSubtype(rhs.type, lhs.type);
            if (!comparable) return mc.badOperands(span, op, lhs, rhs);
            const object: Type = .{ .class = builtins.object_id };
            return mc.makeExpr(span, .boolean, .{ .binary = .{ .op = tir_op, .operand_type = object, .lhs = lhs, .rhs = rhs } });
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
        return mc.makeExpr(span, .{ .class = builtins.string_id }, .{ .concat = parts.items });
    }

    fn checkAssign(mc: *MethodChecker, span: ast.Span, assign: ast.Expr.Assign) Error!*const tir.Expr {
        const variable = try mc.checkVariable(assign.target);
        const value = try mc.checkExpression(assign.value);
        if (assign.op == .assign) {
            return mc.makeExpr(span, variable.type, .{ .assign = .{ .target = variable.target, .value = try mc.coerce(value, variable.type) } });
        }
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
        const operation_type: Type = blk: {
            if (op.isShift()) {
                if (!variable.type.isIntegral() or !value.type.isIntegral()) break :blk null;
                break :blk variable.type.unaryPromoted();
            }
            if (variable.type == .boolean and value.type == .boolean and (op == .bit_and or op == .bit_or or op == .bit_xor)) break :blk .boolean;
            if (!variable.type.isNumeric() or !value.type.isNumeric()) break :blk null;
            break :blk Type.binaryPromoted(variable.type, value.type);
        } orelse return mc.fail(span, "bad operand types for compound assignment: {s} and {s}", .{ try mc.typeName(variable.type), try mc.typeName(value.type) });
        const converted = try mc.convert(value, if (op.isShift()) .int else operation_type);
        return mc.makeExpr(span, variable.type, .{ .compound_assign = .{
            .target = variable.target,
            .op = op,
            .operation_type = operation_type,
            .value = converted,
            .concat = false,
        } });
    }

    fn checkConditional(mc: *MethodChecker, span: ast.Span, conditional: ast.Expr.Conditional) Error!*const tir.Expr {
        const condition = try mc.checkCondition(conditional.condition);
        const then = try mc.checkExpression(conditional.then);
        const otherwise = try mc.checkExpression(conditional.otherwise);
        const result_type: Type = blk: {
            if (then.type.eql(otherwise.type)) break :blk then.type;
            if (then.type.isNumeric() and otherwise.type.isNumeric()) break :blk conditionalNumericType(then, otherwise);
            if (then.type == .null and otherwise.type.isReference()) break :blk otherwise.type;
            if (otherwise.type == .null and then.type.isReference()) break :blk then.type;
            if (mc.c.isSubtype(then.type, otherwise.type)) break :blk otherwise.type;
            if (mc.c.isSubtype(otherwise.type, then.type)) break :blk then.type;
            return mc.fail(span, "incompatible types in conditional: {s} and {s}", .{ try mc.typeName(then.type), try mc.typeName(otherwise.type) });
        };
        return mc.makeExpr(span, result_type, .{ .conditional = .{
            .condition = condition,
            .then = try mc.convert(then, result_type),
            .otherwise = try mc.convert(otherwise, result_type),
        } });
    }

    fn checkCast(mc: *MethodChecker, span: ast.Span, cast: ast.Expr.Cast) Error!*const tir.Expr {
        if (cast.types.len != 1) return mc.fail(span, "intersection casts aren't supported yet", .{});
        const target = try mc.c.resolveType(mc.path, cast.types[0]);
        const operand = try mc.checkExpression(cast.operand);
        if (target.isNumeric() and operand.type.isNumeric()) return mc.convert(operand, target);
        if (target == .boolean and operand.type == .boolean) return operand;
        if (target.isReference() and operand.type.isReference()) {
            if (mc.c.isSubtype(operand.type, target)) return operand;
            return mc.fail(span, "downcasts aren't supported yet", .{});
        }
        return mc.fail(span, "incompatible types: {s} cannot be converted to {s}", .{ try mc.typeName(operand.type), try mc.typeName(target) });
    }

    fn checkCall(mc: *MethodChecker, span: ast.Span, invocation: ast.Expr.Call) Error!*const tir.Expr {
        if (invocation.type_arguments.len > 0) return mc.fail(span, "explicit type arguments aren't supported yet", .{});
        var receiver: ?*const tir.Expr = null;
        var class = mc.class;
        if (invocation.target) |target| switch (try mc.checkOperand(target)) {
            .class => |id| class = id,
            .package => |name| return mc.fail(target.span, "cannot find symbol: {s}", .{name}),
            .value => |object| {
                if (object.type != .class) return mc.fail(target.span, "cannot call methods on {s}", .{try mc.typeName(object.type)});
                class = object.type.class;
                receiver = object;
            },
        };
        const arguments = try mc.c.arena.alloc(*const tir.Expr, invocation.arguments.len);
        for (invocation.arguments, arguments) |argument, *checked| checked.* = try mc.checkExpression(argument);
        const method_id = try mc.resolveMethod(span, class, invocation.name.text, arguments);
        const method = mc.c.methods.items[method_id];
        if (!method.static and receiver == null) {
            return mc.fail(span, "non-static method {s} cannot be referenced from a static context", .{method.name});
        }
        for (arguments, method.params) |*argument, param| argument.* = try mc.convertArgument(argument.*, param);
        return mc.makeExpr(span, method.return_type, .{ .call = .{
            .method = method_id,
            .receiver = if (method.static) null else receiver,
            .arguments = arguments,
        } });
    }

    fn resolveMethod(mc: *MethodChecker, span: ast.Span, class: ClassId, name: []const u8, arguments: []const *const tir.Expr) Error!tir.MethodId {
        var applicable: std.ArrayList(tir.MethodId) = .empty;
        var current: ?ClassId = class;
        while (current) |id| : (current = mc.c.classes.items[id].superclass) {
            for (mc.c.classes.items[id].methods.items) |method_id| {
                const method = mc.c.methods.items[method_id];
                if (!std.mem.eql(u8, method.name, name) or method.params.len != arguments.len) continue;
                if (mc.isApplicable(method, arguments)) try applicable.append(mc.c.arena, method_id);
            }
        }
        if (applicable.items.len == 0) return mc.fail(span, "no suitable method found for {s}({s})", .{ name, try mc.argumentTypes(arguments) });
        for (applicable.items) |candidate| {
            const most_specific = for (applicable.items) |other| {
                if (other != candidate and !mc.isMoreSpecific(candidate, other)) break false;
            } else true;
            if (most_specific) return candidate;
        }
        return mc.fail(span, "reference to {s} is ambiguous", .{name});
    }

    fn isApplicable(mc: *MethodChecker, method: tir.Method, arguments: []const *const tir.Expr) bool {
        for (method.params, arguments) |param, argument| {
            if (!mc.c.invocationConvertible(argument.type, param)) return false;
        }
        return true;
    }

    fn isMoreSpecific(mc: *MethodChecker, candidate: tir.MethodId, other: tir.MethodId) bool {
        const a = mc.c.methods.items[candidate].params;
        const b = mc.c.methods.items[other].params;
        for (a, b) |param_a, param_b| {
            if (!mc.c.invocationConvertible(param_a, param_b)) return false;
        }
        return true;
    }

    fn argumentTypes(mc: *MethodChecker, arguments: []const *const tir.Expr) Allocator.Error![]const u8 {
        var text: std.ArrayList(u8) = .empty;
        for (arguments, 0..) |argument, i| {
            if (i > 0) try text.appendSlice(mc.c.arena, ", ");
            try text.appendSlice(mc.c.arena, try mc.typeName(argument.type));
        }
        return text.items;
    }

    fn convertArgument(mc: *MethodChecker, argument: *const tir.Expr, param: Type) Error!*const tir.Expr {
        if (param.isPrimitive()) return mc.convert(argument, param);
        return argument;
    }

    fn coerce(mc: *MethodChecker, value: *const tir.Expr, target: Type) Error!*const tir.Expr {
        if (value.type.eql(target)) return value;
        if (value.type.isPrimitive() and target.isPrimitive()) {
            if (Type.widensTo(value.type, target)) return mc.convert(value, target);
            if (narrowedConstant(value, target)) |constant| return mc.makeExpr(value.span, target, .{ .constant = constant });
            return mc.fail(value.span, "incompatible types: possible lossy conversion from {s} to {s}", .{ try mc.typeName(value.type), try mc.typeName(target) });
        }
        if (mc.c.isSubtype(value.type, target)) return value;
        return mc.fail(value.span, "incompatible types: {s} cannot be converted to {s}", .{ try mc.typeName(value.type), try mc.typeName(target) });
    }

    fn convert(mc: *MethodChecker, value: *const tir.Expr, target: Type) Allocator.Error!*const tir.Expr {
        if (value.type.eql(target) or !value.type.isPrimitive() or !target.isPrimitive()) return value;
        if (value.kind == .constant) {
            if (foldConversion(value.kind.constant, target)) |constant| return mc.makeConstant(value.span, constant);
        }
        return mc.makeExpr(value.span, target, .{ .convert = value });
    }
};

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

fn foldConversion(constant: tir.Constant, target: Type) ?tir.Constant {
    const wide: i64 = switch (constant) {
        .int => |v| v,
        .char => |v| v,
        .long => |v| v,
        else => return null,
    };
    return switch (target) {
        .long => .{ .long = wide },
        .float => .{ .float = @floatFromInt(wide) },
        .double => .{ .double = @floatFromInt(wide) },
        .int => if (constant == .long) null else .{ .int = @intCast(wide) },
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
