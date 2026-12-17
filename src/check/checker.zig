const std = @import("std");
const ast = @import("../syntax/ast.zig");
const library = @import("../library.zig");
const literals = @import("literals.zig");
const parser = @import("../syntax/parser.zig");
const sexpr = @import("../syntax/sexpr.zig");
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
    library: bool = false,
};

pub const Result = struct {
    program: tir.Program,
    main: ?tir.MethodId,
    diagnostics: []const Diagnostic,
};

pub const Scope = enum { reachable_library, whole_library };

pub fn check(arena: Allocator, sources: []const Source, scope: Scope) Allocator.Error!Result {
    var checker: Checker = .{ .arena = arena };
    for (sources) |source| try checker.declareSource(source);
    checker.requireCoreClasses();
    for (0..checker.classes.items.len) |id| try checker.resolveSupertypes(@intCast(id));
    for (0..checker.classes.items.len) |id| try checker.declareMembers(@intCast(id));
    for (0..checker.classes.items.len) |id| {
        if (scope == .whole_library or !checker.classes.items[id].library) try checker.checkClass(@intCast(id));
    }
    try checker.reachRuntimeRoots();
    try checker.drainReachable();

    const classes = try arena.alloc(tir.Class, checker.classes.items.len);
    for (checker.classes.items, classes) |builder, *class| class.* = .{
        .name = builder.name,
        .binary_name = builder.binary_name,
        .package = builder.package,
        .kind = builder.kind,
        .abstract = builder.abstract,
        .superclass = builder.superclass,
        .interfaces = builder.interfaces.items,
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

const object_type: Type = .{ .class = types.object_id };
const string_type: Type = .{ .class = types.string_id };

const MemberDecl = union(enum) {
    none,
    method: *const ast.Method,
    constructor: *const ast.Constructor,
    default_constructor,
};

const Special = enum { none, enumeration, record };

const ClassBuilder = struct {
    special: Special = .none,
    name: []const u8,
    binary_name: []const u8,
    package: []const u8,
    kind: tir.ClassKind,
    abstract: bool,
    superclass: ?ClassId,
    enclosing: ?ClassId,
    source_path: ?[]const u8,
    decl: ?*const ast.TypeDecl,
    members: []const ast.Member,
    implicit: bool,
    library: bool,
    interfaces: std.ArrayList(ClassId) = .empty,
    methods: std.ArrayList(tir.MethodId) = .empty,
    fields: std.ArrayList(tir.FieldId) = .empty,
    static_init: ?tir.MethodId = null,
};

const Checker = struct {
    arena: Allocator,
    diagnostics: std.ArrayList(Diagnostic) = .empty,
    classes: std.ArrayList(ClassBuilder) = .empty,
    methods: std.ArrayList(tir.Method) = .empty,
    method_decls: std.ArrayList(MemberDecl) = .empty,
    fields: std.ArrayList(tir.Field) = .empty,
    field_inits: std.ArrayList(?*const ast.Expr) = .empty,
    field_members: std.ArrayList(?usize) = .empty,
    field_final: std.ArrayList(bool) = .empty,
    constant_guard: std.AutoHashMapUnmanaged(tir.FieldId, void) = .empty,
    reached_methods: std.AutoHashMapUnmanaged(tir.MethodId, void) = .empty,
    reached_classes: std.AutoHashMapUnmanaged(ClassId, void) = .empty,
    pending_methods: std.ArrayList(tir.MethodId) = .empty,
    pending_classes: std.ArrayList(ClassId) = .empty,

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

    fn pathOf(c: *const Checker, id: ClassId) []const u8 {
        return c.classes.items[id].source_path orelse "<builtin>";
    }

    fn requireCoreClasses(c: *const Checker) void {
        for ([_]struct { ClassId, []const u8 }{ .{ types.object_id, "java.lang.Object" }, .{ types.string_id, "java.lang.String" } }) |core| {
            const id, const name = core;
            if (id >= c.classes.items.len or !std.mem.eql(u8, c.classes.items[id].binary_name, name)) {
                std.debug.panic("the class library must declare {s} as class {d}", .{ name, id });
            }
        }
    }

    fn addMethod(c: *Checker, owner: ClassId, method: tir.Method, decl: MemberDecl) Allocator.Error!void {
        const id: tir.MethodId = @intCast(c.methods.items.len);
        try c.methods.append(c.arena, method);
        try c.method_decls.append(c.arena, decl);
        try c.classes.items[owner].methods.append(c.arena, id);
    }

    fn addField(c: *Checker, owner: ClassId, field: tir.Field, init: ?*const ast.Expr, member_index: ?usize, final: bool) Allocator.Error!void {
        const id: tir.FieldId = @intCast(c.fields.items.len);
        try c.fields.append(c.arena, field);
        try c.field_inits.append(c.arena, init);
        try c.field_members.append(c.arena, member_index);
        try c.field_final.append(c.arena, final);
        try c.classes.items[owner].fields.append(c.arena, id);
    }

    fn declareSource(c: *Checker, source: Source) Allocator.Error!void {
        const package = if (source.unit.package) |declared| try joinNames(c.arena, declared.name.parts) else "";
        var implicit_members: std.ArrayList(ast.Member) = .empty;
        for (source.unit.members) |member| switch (member) {
            .type => |decl| try c.declareType(decl, source, package, null),
            else => try implicit_members.append(c.arena, member),
        };
        if (implicit_members.items.len == 0) return;
        const name = std.fs.path.stem(source.path);
        try c.classes.append(c.arena, .{
            .name = name,
            .binary_name = name,
            .package = package,
            .kind = .class,
            .abstract = false,
            .superclass = types.object_id,
            .enclosing = null,
            .source_path = source.path,
            .decl = null,
            .members = implicit_members.items,
            .implicit = true,
            .library = source.library,
        });
    }

    fn declareType(c: *Checker, decl: *const ast.TypeDecl, source: Source, package: []const u8, enclosing: ?ClassId) Allocator.Error!void {
        const kind: tir.ClassKind, const special: Special = switch (decl.kind) {
            .class => .{ .class, .none },
            .interface => .{ .interface, .none },
            .@"enum" => .{ .class, .enumeration },
            .record => .{ .class, .record },
            .annotation => return c.note(source.path, decl.name.span, "annotation declarations aren't supported yet", .{}),
        };
        if (enclosing != null and decl.kind == .class and !decl.modifiers.flags.static) {
            return c.note(source.path, decl.name.span, "inner classes aren't supported yet (declare '{s}' static)", .{decl.name.text});
        }
        if (decl.type_params.len > 0) return c.note(source.path, decl.name.span, "generic classes aren't supported yet", .{});
        const binary_name = if (enclosing) |outer|
            try std.fmt.allocPrint(c.arena, "{s}${s}", .{ c.classes.items[outer].binary_name, decl.name.text })
        else if (package.len > 0)
            try std.fmt.allocPrint(c.arena, "{s}.{s}", .{ package, decl.name.text })
        else
            decl.name.text;
        const id: ClassId = @intCast(c.classes.items.len);
        const members = switch (special) {
            .none => decl.members,
            .enumeration => try c.enumMembers(decl, source.path, binary_name),
            .record => try c.recordMembers(decl),
        };
        try c.classes.append(c.arena, .{
            .special = special,
            .name = decl.name.text,
            .binary_name = binary_name,
            .package = package,
            .kind = kind,
            .abstract = kind == .interface or decl.modifiers.flags.abstract,
            .superclass = if (id == types.object_id) null else types.object_id,
            .enclosing = enclosing,
            .source_path = source.path,
            .decl = decl,
            .members = members,
            .implicit = false,
            .library = source.library,
        });
        for (decl.members) |member| switch (member) {
            .type => |nested| try c.declareType(nested, source, package, id),
            else => {},
        };
    }

    fn generatedMembers(c: *Checker, class_name: []const u8, text: []const u8) Allocator.Error![]const ast.Member {
        const wrapped = try std.fmt.allocPrint(c.arena, "class {s} {{ {s} }}", .{ class_name, text });
        const result = try parser.parse(c.arena, wrapped);
        if (result.diagnostics.len > 0) std.debug.panic("generated member failed to parse: {s}\n{s}", .{ result.diagnostics[0].message, wrapped });
        return result.unit.members[0].type.members;
    }

    fn enumMembers(c: *Checker, decl: *const ast.TypeDecl, path: []const u8, binary_name: []const u8) Allocator.Error![]const ast.Member {
        const arena = c.arena;
        const name = decl.name.text;
        const enum_type: ast.Type = .{ .span = decl.name.span, .kind = .{ .named = try arena.dupe(ast.Type.Segment, &.{.{ .name = decl.name, .arguments = null }}) } };
        var members: std.ArrayList(ast.Member) = .empty;
        var names: std.ArrayList(u8) = .empty;
        for (decl.constants, 0..) |constant, ordinal| {
            if (constant.body != null) try c.note(path, constant.name.span, "enum constants with bodies aren't supported yet", .{});
            const name_literal = try arena.create(ast.Expr);
            name_literal.* = .{ .span = constant.name.span, .kind = .{ .literal = .{ .kind = .string, .text = try std.fmt.allocPrint(arena, "\"{s}\"", .{constant.name.text}) } } };
            const ordinal_literal = try arena.create(ast.Expr);
            ordinal_literal.* = .{ .span = constant.name.span, .kind = .{ .literal = .{ .kind = .integer, .text = try std.fmt.allocPrint(arena, "{d}", .{ordinal}) } } };
            var arguments: std.ArrayList(*const ast.Expr) = .empty;
            try arguments.appendSlice(arena, &.{ name_literal, ordinal_literal });
            if (constant.arguments) |extra| try arguments.appendSlice(arena, extra);
            const creation = try arena.create(ast.Expr);
            creation.* = .{ .span = constant.span, .kind = .{ .new = .{ .outer = null, .type = enum_type, .arguments = arguments.items, .body = null } } };
            try members.append(arena, .{ .field = .{
                .modifiers = .{ .flags = .{ .public = true, .static = true, .final = true } },
                .type = enum_type,
                .declarators = try arena.dupe(ast.Declarator, &.{.{ .name = constant.name, .dims = 0, .init = creation }}),
                .span = constant.span,
            } });
            if (ordinal > 0) try names.appendSlice(arena, ", ");
            try names.appendSlice(arena, constant.name.text);
        }
        const canonical = try arena.dupe(u8, binary_name);
        std.mem.replaceScalar(u8, canonical, '$', '.');
        const text = try std.fmt.allocPrint(arena,
            \\private static final {0s}[] $VALUES = {{ {1s} }};
            \\public static {0s}[] values() {{
            \\    {0s}[] copy = new {0s}[$VALUES.length];
            \\    for (int i = 0; i < copy.length; i++) copy[i] = $VALUES[i];
            \\    return copy;
            \\}}
            \\public static {0s} valueOf(String name) {{
            \\    for ({0s} value : $VALUES) if (value.name().equals(name)) return value;
            \\    throw new IllegalArgumentException("No enum constant {2s}." + name);
            \\}}
        , .{ name, names.items, canonical });
        try members.appendSlice(arena, try c.generatedMembers(name, text));
        try members.appendSlice(arena, decl.members);
        return members.items;
    }

    fn recordMembers(c: *Checker, decl: *const ast.TypeDecl) Allocator.Error![]const ast.Member {
        const arena = c.arena;
        const name = decl.name.text;
        const type_texts = try arena.alloc([]const u8, decl.components.len);
        for (decl.components, type_texts) |component, *text| {
            var out: std.Io.Writer.Allocating = .init(arena);
            sexpr.writeType(&out.writer, component.type) catch return error.OutOfMemory;
            text.* = out.written();
        }
        var text: std.ArrayList(u8) = .empty;
        for (decl.components, type_texts) |component, type_text| {
            try text.print(arena, "private final {s} {s};\n", .{ type_text, component.name.text });
        }
        if (!c.hasCanonicalConstructor(decl, type_texts)) {
            try text.print(arena, "public {s}(", .{name});
            for (decl.components, type_texts, 0..) |component, type_text, i| {
                try text.print(arena, "{s}{s} {s}", .{ if (i > 0) ", " else "", type_text, component.name.text });
            }
            try text.appendSlice(arena, ") {");
            for (decl.components) |component| try text.print(arena, " this.{0s} = {0s};", .{component.name.text});
            try text.appendSlice(arena, " }\n");
        }
        for (decl.components, type_texts) |component, type_text| {
            if (declaresMethod(decl, component.name.text, 0)) continue;
            try text.print(arena, "public {s} {s}() {{ return this.{s}; }}\n", .{ type_text, component.name.text, component.name.text });
        }
        if (!declaresMethod(decl, "toString", 0)) {
            try text.print(arena, "public String toString() {{ return \"{s}[\"", .{name});
            for (decl.components, 0..) |component, i| {
                try text.print(arena, " + \"{s}{s}=\" + this.{s}", .{ if (i > 0) ", " else "", component.name.text, component.name.text });
            }
            try text.appendSlice(arena, " + \"]\"; }\n");
        }
        if (!declaresMethod(decl, "equals", 1)) {
            try text.print(arena, "public boolean equals(Object o) {{ if (this == o) return true; if (!(o instanceof {0s})) return false; {0s} other = ({0s}) o; return true", .{name});
            for (decl.components) |component| {
                const field = component.name.text;
                if (component.type.kind == .primitive) {
                    try text.print(arena, " && this.{0s} == other.{0s}", .{field});
                } else {
                    try text.print(arena, " && (this.{0s} == null ? other.{0s} == null : this.{0s}.equals(other.{0s}))", .{field});
                }
            }
            try text.appendSlice(arena, "; }\n");
        }
        if (!declaresMethod(decl, "hashCode", 0)) {
            try text.appendSlice(arena, "public int hashCode() { int h = 0;");
            for (decl.components) |component| {
                const field = component.name.text;
                const hash = switch (component.type.kind) {
                    .primitive => |primitive| switch (primitive) {
                        .boolean => try std.fmt.allocPrint(arena, "(this.{s} ? 1231 : 1237)", .{field}),
                        .long => try std.fmt.allocPrint(arena, "(int) (this.{0s} ^ (this.{0s} >>> 32))", .{field}),
                        .float, .double => try std.fmt.allocPrint(arena, "(int) this.{s}", .{field}),
                        else => try std.fmt.allocPrint(arena, "this.{s}", .{field}),
                    },
                    else => try std.fmt.allocPrint(arena, "(this.{0s} == null ? 0 : this.{0s}.hashCode())", .{field}),
                };
                try text.print(arena, " h = 31 * h + {s};", .{hash});
            }
            try text.appendSlice(arena, " return h; }\n");
        }
        var members: std.ArrayList(ast.Member) = .empty;
        try members.appendSlice(arena, try c.generatedMembers(name, text.items));
        try members.appendSlice(arena, decl.members);
        return members.items;
    }

    fn hasCanonicalConstructor(c: *Checker, decl: *const ast.TypeDecl, type_texts: []const []const u8) bool {
        for (decl.members) |member| {
            if (member != .constructor) continue;
            const params = member.constructor.params orelse return true;
            if (params.len != type_texts.len) continue;
            const matches = for (params, type_texts) |param, expected| {
                var out: std.Io.Writer.Allocating = .init(c.arena);
                sexpr.writeType(&out.writer, param.type) catch return false;
                if (!std.mem.eql(u8, out.written(), expected)) break false;
            } else true;
            if (matches) return true;
        }
        return false;
    }

    fn resolveSupertypes(c: *Checker, id: ClassId) Allocator.Error!void {
        const decl = c.classes.items[id].decl orelse return;
        const path = c.pathOf(id);
        const kind = c.classes.items[id].kind;
        switch (c.classes.items[id].special) {
            .none => {},
            .enumeration => c.classes.items[id].superclass = c.findClassByQualifiedName("java.lang.Enum"),
            .record => c.classes.items[id].superclass = c.findClassByQualifiedName("java.lang.Record"),
        }
        if (kind == .class and decl.kind == .class and decl.extends.len > 0) {
            if (c.resolveClassType(id, decl.extends[0])) |super_id| {
                if (c.classes.items[super_id].kind == .interface) {
                    try c.note(path, decl.extends[0].span, "a class cannot extend interface {s}", .{c.classes.items[super_id].name});
                } else if (c.isSubclass(super_id, id)) {
                    try c.note(path, decl.name.span, "cyclic inheritance involving {s}", .{decl.name.text});
                } else c.classes.items[id].superclass = super_id;
            } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.CheckError => {},
            }
        }
        const interface_types = if (kind == .interface) decl.extends else decl.implements;
        for (interface_types) |syntax| {
            const iface = c.resolveClassType(id, syntax) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.CheckError => continue,
            };
            if (c.classes.items[iface].kind != .interface) {
                try c.note(path, syntax.span, "{s} is not an interface", .{c.classes.items[iface].name});
                continue;
            }
            try c.classes.items[id].interfaces.append(c.arena, iface);
        }
    }

    fn resolveClassType(c: *Checker, context: ClassId, syntax: ast.Type) Error!ClassId {
        const resolved = try c.resolveType(context, syntax);
        if (resolved != .class) {
            try c.note(c.pathOf(context), syntax.span, "expected a class type", .{});
            return error.CheckError;
        }
        return resolved.class;
    }

    fn declareMembers(c: *Checker, id: ClassId) Allocator.Error!void {
        const builder = c.classes.items[id];
        const path = builder.source_path orelse return;
        var has_constructor = false;
        for (builder.members, 0..) |*member, member_index| switch (member.*) {
            .field => |field| {
                const static = field.modifiers.flags.static or builder.implicit or builder.kind == .interface;
                const final = field.modifiers.flags.final or builder.kind == .interface;
                const base = c.resolveType(id, field.type) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.CheckError => continue,
                };
                for (field.declarators) |declarator| {
                    try c.addField(id, .{
                        .name = declarator.name.text,
                        .owner = id,
                        .type = try c.arrayOf(base, declarator.dims),
                        .static = static,
                        .span = declarator.name.span,
                    }, declarator.init, member_index, final);
                }
            },
            .method => |*method| try c.declareMethod(id, path, method, builder),
            .constructor => |*constructor| {
                has_constructor = true;
                try c.declareConstructor(id, path, constructor);
            },
            .initializer, .type => {},
        };
        if (!has_constructor and builder.kind == .class) {
            try c.addMethod(id, .{
                .name = "<init>",
                .owner = id,
                .kind = .constructor,
                .abstract = false,
                .private = false,
                .params = if (builder.special == .enumeration) &.{ string_type, .int } else &.{},
                .return_type = .void,
                .body = .unchecked,
                .span = if (builder.decl) |decl| decl.name.span else .{ .start = 0, .end = 0 },
            }, .default_constructor);
        }
    }

    fn resolveParams(c: *Checker, id: ClassId, params: []const ast.Param) Error![]const Type {
        const resolved = try c.arena.alloc(Type, params.len);
        for (params, resolved) |param, *param_type| {
            if (param.variadic) {
                try c.note(c.pathOf(id), param.name.span, "varargs aren't supported yet", .{});
                return error.CheckError;
            }
            param_type.* = try c.resolveType(id, param.type);
        }
        return resolved;
    }

    fn declareMethod(c: *Checker, owner: ClassId, path: []const u8, method: *const ast.Method, builder: ClassBuilder) Allocator.Error!void {
        if (method.type_params.len > 0) return c.note(path, method.name.span, "generic methods aren't supported yet", .{});
        const flags = method.modifiers.flags;
        const static = flags.static or builder.implicit;
        const abstract = flags.abstract or (builder.kind == .interface and !static and !flags.default and method.body == null);
        if (flags.native and !builder.library) return c.note(path, method.name.span, "native methods aren't supported", .{});
        if (method.body == null and !abstract and !flags.native) {
            return c.note(path, method.name.span, "missing method body, or declare abstract", .{});
        }
        if (abstract and builder.kind == .class and !builder.abstract) {
            try c.note(path, method.name.span, "{s} is not abstract and declares abstract method {s}", .{ builder.name, method.name.text });
        }
        const params = c.resolveParams(owner, method.params) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CheckError => return,
        };
        const return_type = c.resolveType(owner, method.return_type) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CheckError => return,
        };
        try c.addMethod(owner, .{
            .name = method.name.text,
            .owner = owner,
            .kind = if (static) .static else .instance,
            .abstract = abstract,
            .private = flags.private,
            .params = params,
            .return_type = return_type,
            .body = if (flags.native) .native else .unchecked,
            .span = method.span,
        }, .{ .method = method });
    }

    fn declareConstructor(c: *Checker, owner: ClassId, path: []const u8, constructor: *const ast.Constructor) Allocator.Error!void {
        if (c.classes.items[owner].kind == .interface) return c.note(path, constructor.span, "interfaces cannot have constructors", .{});
        const declared = c.resolveParams(owner, c.constructorParams(owner, constructor)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CheckError => return,
        };
        const params = if (c.classes.items[owner].special == .enumeration)
            try std.mem.concat(c.arena, Type, &.{ &.{ string_type, .int }, declared })
        else
            declared;
        try c.addMethod(owner, .{
            .name = "<init>",
            .owner = owner,
            .kind = .constructor,
            .abstract = false,
            .private = constructor.modifiers.flags.private,
            .params = params,
            .return_type = .void,
            .body = .unchecked,
            .span = constructor.span,
        }, .{ .constructor = constructor });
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

    fn resolveType(c: *Checker, context: ClassId, syntax: ast.Type) Error!Type {
        const path = c.pathOf(context);
        switch (syntax.kind) {
            .primitive => |primitive| return switch (primitive) {
                inline else => |tag| @unionInit(Type, @tagName(tag), {}),
            },
            .array => |element| return c.arrayOf(try c.resolveType(context, element.*), 1),
            .annotated => |annotated| return c.resolveType(context, annotated.type.*),
            .wildcard => {
                try c.note(path, syntax.span, "wildcards aren't supported yet", .{});
                return error.CheckError;
            },
            .named => |segments| {
                for (segments) |segment| if (segment.arguments != null) {
                    try c.note(path, syntax.span, "generic types aren't supported yet", .{});
                    return error.CheckError;
                };
                const id = try c.findClassBySegments(context, segments) orelse {
                    try c.note(path, syntax.span, "cannot find class {s}", .{try segmentsText(c.arena, segments)});
                    return error.CheckError;
                };
                return .{ .class = id };
            },
        }
    }

    fn findClassBySegments(c: *Checker, context: ClassId, segments: []const ast.Type.Segment) Allocator.Error!?ClassId {
        if (c.findClass(context, segments[0].name.text)) |first| {
            var current = first;
            for (segments[1..]) |segment| current = c.findNested(current, segment.name.text) orelse return null;
            return current;
        }
        var split = segments.len - 1;
        while (split > 0) : (split -= 1) {
            const qualified = try segmentsText(c.arena, segments[0 .. split + 1]);
            if (c.findClassByQualifiedName(qualified)) |found| {
                var current = found;
                for (segments[split + 1 ..]) |segment| current = c.findNested(current, segment.name.text) orelse return null;
                return current;
            }
        }
        return null;
    }

    fn findNested(c: *const Checker, outer: ClassId, name: []const u8) ?ClassId {
        for (c.classes.items, 0..) |class, id| {
            if (class.enclosing == outer and std.mem.eql(u8, class.name, name)) return @intCast(id);
        }
        return null;
    }

    fn findClass(c: *const Checker, context: ?ClassId, name: []const u8) ?ClassId {
        var current = context;
        while (current) |id| : (current = c.classes.items[id].enclosing) {
            if (c.enclosing_or_self_named(id, name)) |found| return found;
        }
        for (c.classes.items, 0..) |class, id| {
            if (class.enclosing != null or !std.mem.eql(u8, class.name, name)) continue;
            const visible = !class.library or std.mem.eql(u8, class.package, "java.lang") or
                (context != null and std.mem.eql(u8, class.package, c.classes.items[context.?].package));
            if (visible) return @intCast(id);
        }
        return null;
    }

    fn enclosing_or_self_named(c: *const Checker, id: ClassId, name: []const u8) ?ClassId {
        if (c.findNested(id, name)) |nested| return nested;
        var super = c.classes.items[id].superclass;
        while (super) |super_id| : (super = c.classes.items[super_id].superclass) {
            if (c.findNested(super_id, name)) |nested| return nested;
        }
        return null;
    }

    fn findClassByQualifiedName(c: *const Checker, qualified: []const u8) ?ClassId {
        for (c.classes.items, 0..) |class, id| {
            if (class.enclosing != null) continue;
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

    fn implementsInterface(c: *const Checker, from: ClassId, iface: ClassId) bool {
        var current: ?ClassId = from;
        while (current) |id| : (current = c.classes.items[id].superclass) {
            if (id == iface) return true;
            for (c.classes.items[id].interfaces.items) |direct| {
                if (c.implementsInterface(direct, iface)) return true;
            }
        }
        return false;
    }

    fn isSubtype(c: *const Checker, from: Type, to: Type) bool {
        if (from.eql(to)) return true;
        return switch (from) {
            .null => to.isReference(),
            .class => |id| to == .class and (to.class == types.object_id or c.implementsInterface(id, to.class)),
            .array => |element| switch (to) {
                .class => |target| target == types.object_id,
                .array => |target_element| element.isReference() and target_element.isReference() and c.isSubtype(element.*, target_element.*),
                else => false,
            },
            else => false,
        };
    }

    fn isInterface(c: *const Checker, t: Type) bool {
        return t == .class and c.classes.items[t.class].kind == .interface;
    }

    fn castable(c: *const Checker, from: Type, to: Type) bool {
        if (c.isSubtype(from, to) or c.isSubtype(to, from)) return true;
        if (from == .class and to == .class) {
            return c.classes.items[from.class].kind == .interface or c.classes.items[to.class].kind == .interface;
        }
        return false;
    }

    fn commonSupertype(c: *const Checker, a: Type, b: Type) Type {
        if (c.isSubtype(a, b)) return b;
        if (c.isSubtype(b, a)) return a;
        if (a == .class and b == .class) {
            var current: ?ClassId = c.classes.items[a.class].superclass;
            while (current) |id| : (current = c.classes.items[id].superclass) {
                if (c.isSubtype(b, .{ .class = id })) return .{ .class = id };
            }
        }
        return object_type;
    }

    fn invocationConvertible(c: *const Checker, from: Type, to: Type) bool {
        return from.eql(to) or Type.widensTo(from, to) or c.isSubtype(from, to);
    }

    fn findField(c: *const Checker, class: ClassId, name: []const u8) ?tir.FieldId {
        var current: ?ClassId = class;
        while (current) |id| : (current = c.classes.items[id].superclass) {
            for (c.classes.items[id].fields.items) |field_id| {
                if (std.mem.eql(u8, c.fields.items[field_id].name, name)) return field_id;
            }
            for (c.classes.items[id].interfaces.items) |iface| {
                if (c.findField(iface, name)) |field_id| return field_id;
            }
        }
        return null;
    }

    fn checkClass(c: *Checker, id: ClassId) Allocator.Error!void {
        const path = c.classes.items[id].source_path orelse return;
        const method_count = c.classes.items[id].methods.items.len;
        for (0..method_count) |index| try c.checkMethod(c.classes.items[id].methods.items[index]);
        try c.checkStaticInit(id, path);
    }

    fn checkMethod(c: *Checker, method_id: tir.MethodId) Allocator.Error!void {
        const method = c.methods.items[method_id];
        const id = method.owner;
        const path = c.classes.items[id].source_path orelse return;
        const code: ?tir.Code = switch (c.method_decls.items[method_id]) {
            .none => null,
            .method => |decl| if (decl.body) |body| blk: {
                var mc = MethodChecker.start(c, id, path, method);
                try mc.declareParams(decl.params);
                break :blk mc.finish(try mc.checkStatements(body.statements));
            } else null,
            .constructor => |decl| try c.checkConstructor(id, path, method, c.constructorParams(id, decl), decl.body.statements, decl.params == null),
            .default_constructor => try c.checkConstructor(id, path, method, &.{}, &.{}, false),
        };
        if (code) |checked| c.methods.items[method_id].body = .{ .code = checked };
    }

    fn reachRuntimeRoots(c: *Checker) Allocator.Error!void {
        const runtime = c.findClassByQualifiedName("java.lang.JavaiRuntime") orelse return;
        for (c.classes.items[runtime].methods.items) |method_id| try c.reachMethod(method_id);
    }

    fn drainReachable(c: *Checker) Allocator.Error!void {
        while (true) {
            if (c.pending_classes.pop()) |id| {
                try c.checkStaticInit(id, c.classes.items[id].source_path orelse continue);
            } else if (c.pending_methods.pop()) |method_id| {
                try c.checkMethod(method_id);
            } else return;
        }
    }

    fn reachClass(c: *Checker, id: ClassId) Allocator.Error!void {
        var current: ?ClassId = id;
        while (current) |class_id| : (current = c.classes.items[class_id].superclass) {
            if (!c.classes.items[class_id].library) continue;
            if ((try c.reached_classes.getOrPut(c.arena, class_id)).found_existing) return;
            try c.pending_classes.append(c.arena, class_id);
        }
    }

    fn reachMethod(c: *Checker, method_id: tir.MethodId) Allocator.Error!void {
        const owner = c.methods.items[method_id].owner;
        try c.reachClass(owner);
        if (!c.classes.items[owner].library) return;
        if ((try c.reached_methods.getOrPut(c.arena, method_id)).found_existing) return;
        try c.pending_methods.append(c.arena, method_id);
    }

    fn reachOverrides(c: *Checker, method_id: tir.MethodId) Allocator.Error!void {
        try c.reachMethod(method_id);
        const method = c.methods.items[method_id];
        for (c.classes.items, 0..) |class, id| {
            if (!class.library or !c.isSubtype(.{ .class = @intCast(id) }, .{ .class = method.owner })) continue;
            for (class.methods.items) |candidate_id| {
                const candidate = c.methods.items[candidate_id];
                if (candidate.kind == .instance and std.mem.eql(u8, candidate.name, method.name) and sameTypes(candidate.params, method.params)) {
                    try c.reachMethod(candidate_id);
                }
            }
        }
    }

    fn reachExpr(c: *Checker, kind: tir.Expr.Kind) Allocator.Error!void {
        switch (kind) {
            .call => |call| switch (call.dispatch) {
                .static, .special => try c.reachMethod(call.method),
                .virtual, .interface => try c.reachOverrides(call.method),
            },
            .new_object => |creation| try c.reachMethod(creation.constructor),
            .static_field => |field_id| try c.reachClass(c.fields.items[field_id].owner),
            .concat => |parts| for (parts) |part| {
                const converts_by_call = switch (part.type) {
                    .class => |id| id != types.string_id,
                    .array => true,
                    else => false,
                };
                if (converts_by_call) return c.reachOverrides(c.methodNamed(types.object_id, "toString"));
            },
            else => {},
        }
    }

    fn methodNamed(c: *const Checker, class: ClassId, name: []const u8) tir.MethodId {
        for (c.classes.items[class].methods.items) |method_id| {
            if (std.mem.eql(u8, c.methods.items[method_id].name, name)) return method_id;
        }
        std.debug.panic("the class library is missing {s}.{s}", .{ c.classes.items[class].name, name });
    }

    fn constructorParams(c: *const Checker, id: ClassId, constructor: *const ast.Constructor) []const ast.Param {
        if (constructor.params) |params| return params;
        const decl = c.classes.items[id].decl orelse return &.{};
        return decl.components;
    }

    fn checkConstructor(c: *Checker, id: ClassId, path: []const u8, method: tir.Method, params: []const ast.Param, body: []const ast.Stmt, compact: bool) Allocator.Error!tir.Code {
        var mc = MethodChecker.start(c, id, path, method);
        if (c.classes.items[id].special == .enumeration) {
            _ = try mc.declareLocal("$name", string_type);
            _ = try mc.declareLocal("$ordinal", .int);
        }
        try mc.declareParams(params);
        var statements: std.ArrayList(tir.Stmt) = .empty;
        const explicit = if (body.len > 0 and body[0].kind == .expr and body[0].kind.expr.kind == .constructor_call)
            body[0].kind.expr
        else
            null;
        const calls_this = if (explicit) |call| call.kind.constructor_call.kind == .this else false;
        if (explicit) |call| {
            if (mc.checkConstructorCall(call.span, call.kind.constructor_call)) |checked| {
                if (checked) |value| try statements.append(c.arena, .{ .expr = value });
            } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.CheckError => {},
            }
        } else if (mc.implicitSuperCall(method.span)) |checked| {
            if (checked) |value| try statements.append(c.arena, .{ .expr = value });
        } else |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CheckError => {},
        }
        if (!calls_this) try mc.appendInstanceInitializers(&statements);
        const rest = if (explicit != null) body[1..] else body;
        try statements.appendSlice(c.arena, try mc.checkStatements(rest));
        if (compact) try mc.appendComponentAssignments(&statements, params);
        return mc.finish(statements.items);
    }

    fn checkStaticInit(c: *Checker, id: ClassId, path: []const u8) Allocator.Error!void {
        const builder = c.classes.items[id];
        const init_method: tir.Method = .{
            .name = "<clinit>",
            .owner = id,
            .kind = .static,
            .abstract = false,
            .private = true,
            .params = &.{},
            .return_type = .void,
            .body = .unchecked,
            .span = .{ .start = 0, .end = 0 },
        };
        var mc = MethodChecker.start(c, id, path, init_method);
        var statements: std.ArrayList(tir.Stmt) = .empty;
        for (builder.members, 0..) |member, member_index| switch (member) {
            .field => {
                for (builder.fields.items) |field_id| {
                    if (c.field_members.items[field_id] != member_index or !c.fields.items[field_id].static) continue;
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
        var method = init_method;
        method.body = .{ .code = mc.finish(statements.items) };
        try c.addMethod(id, method, .none);
        c.classes.items[id].static_init = method_id;
    }

    fn findMain(c: *const Checker) ?tir.MethodId {
        for (c.classes.items) |class| {
            if (class.source_path == null or class.library) continue;
            for (class.methods.items) |method_id| {
                const method = c.methods.items[method_id];
                if (!std.mem.eql(u8, method.name, "main") or method.return_type != .void or method.kind != .static) continue;
                const takes_args = method.params.len == 1 and method.params[0] == .array and
                    method.params[0].array.eql(string_type);
                if (method.params.len == 0 or takes_args) return method_id;
            }
        }
        return null;
    }
};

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

const JumpKind = enum { loop, switch_statement, switch_expression, label };

const Jump = struct {
    label: ?[]const u8,
    target: tir.TargetId,
    kind: JumpKind,
    yields: ?*std.ArrayList(*tir.Yield) = null,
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
    static_context: bool,
    locals: std.ArrayList(tir.Local) = .empty,
    scope: std.ArrayList(Binding) = .empty,
    jumps: std.ArrayList(Jump) = .empty,
    target_count: u32 = 0,
    param_count: u32 = 0,

    fn start(c: *Checker, class: ClassId, path: []const u8, method: tir.Method) MethodChecker {
        var mc: MethodChecker = .{
            .c = c,
            .class = class,
            .path = path,
            .return_type = method.return_type,
            .static_context = method.kind == .static,
        };
        if (!mc.static_context) {
            mc.locals.append(c.arena, .{ .name = "this", .type = .{ .class = class } }) catch {};
            mc.param_count = 1;
        }
        return mc;
    }

    fn declareParams(mc: *MethodChecker, params: []const ast.Param) Allocator.Error!void {
        for (params) |param| {
            const param_type = mc.c.resolveType(mc.class, param.type) catch object_type;
            _ = try mc.declareLocal(param.name.text, param_type);
        }
        mc.param_count = @intCast(mc.locals.items.len);
    }

    fn finish(mc: *MethodChecker, statements: []const tir.Stmt) tir.Code {
        return .{
            .locals = mc.locals.items,
            .param_count = mc.param_count,
            .statements = statements,
            .target_count = mc.target_count,
        };
    }

    fn fail(mc: *MethodChecker, span: ast.Span, comptime format: []const u8, args: anytype) Error {
        try mc.c.note(mc.path, span, format, args);
        return error.CheckError;
    }

    fn create(mc: *MethodChecker, value: anytype) Allocator.Error!*@TypeOf(value) {
        const pointer = try mc.c.arena.create(@TypeOf(value));
        pointer.* = value;
        return pointer;
    }

    fn makeExpr(mc: *MethodChecker, span: ast.Span, t: Type, kind: tir.Expr.Kind) Allocator.Error!*const tir.Expr {
        try mc.c.reachExpr(kind);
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
            .string => string_type,
            .null => .null,
        };
        return mc.makeExpr(span, t, .{ .constant = constant });
    }

    fn typeName(mc: *MethodChecker, t: Type) Allocator.Error![]const u8 {
        return mc.c.typeName(t);
    }

    fn thisExpr(mc: *MethodChecker, span: ast.Span) Error!*const tir.Expr {
        if (mc.static_context) return mc.fail(span, "non-static variable this cannot be referenced from a static context", .{});
        return mc.makeExpr(span, .{ .class = mc.class }, .{ .local = 0 });
    }

    fn declareLocal(mc: *MethodChecker, name: []const u8, t: Type) Allocator.Error!tir.LocalId {
        const id: tir.LocalId = @intCast(mc.locals.items.len);
        try mc.locals.append(mc.c.arena, .{ .name = name, .type = t });
        try mc.scope.append(mc.c.arena, .{ .name = name, .local = id });
        return id;
    }

    fn hiddenLocal(mc: *MethodChecker, t: Type) Allocator.Error!tir.LocalId {
        const id: tir.LocalId = @intCast(mc.locals.items.len);
        try mc.locals.append(mc.c.arena, .{ .name = "$hidden", .type = t });
        return id;
    }

    fn newTarget(mc: *MethodChecker) tir.TargetId {
        defer mc.target_count += 1;
        return mc.target_count;
    }

    fn checkStatements(mc: *MethodChecker, statements: []const ast.Stmt) Allocator.Error![]const tir.Stmt {
        const scope_mark = mc.scope.items.len;
        defer mc.scope.shrinkRetainingCapacity(scope_mark);
        return mc.checkStatementsInScope(statements);
    }

    fn checkStatementsInScope(mc: *MethodChecker, statements: []const ast.Stmt) Allocator.Error![]const tir.Stmt {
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
            .expr => |value| {
                if (value.kind == .constructor_call) return mc.fail(value.span, "call to {s}() must be the first statement in a constructor", .{@tagName(value.kind.constructor_call.kind)});
                return .{ .expr = try mc.checkExpression(value) };
            },
            .@"if" => |branch| {
                const condition = try mc.checkCondition(branch.condition);
                return .{ .@"if" = .{
                    .condition = condition,
                    .then = try mc.checkNestedStatement(branch.then),
                    .otherwise = if (branch.otherwise) |otherwise| try mc.checkNestedStatement(otherwise) else null,
                } };
            },
            .@"while", .do_while, .@"for", .for_each => return mc.checkLoop(statement, null),
            .labeled => |labeled| return mc.checkLabeled(labeled),
            .@"break" => |label| return .{ .@"break" = try mc.findJump(statement.span, label, .@"break") },
            .@"continue" => |label| return .{ .@"continue" = try mc.findJump(statement.span, label, .@"continue") },
            .@"return" => |value| return .{ .@"return" = try mc.checkReturn(statement.span, value) },
            .throw => |value| {
                const thrown = try mc.checkExpression(value);
                if (!mc.isThrowable(thrown.type)) return mc.fail(value.span, "incompatible types: {s} cannot be converted to Throwable", .{try mc.typeName(thrown.type)});
                return .{ .throw = thrown };
            },
            .@"try" => |try_statement| return mc.checkTry(statement.span, try_statement),
            .@"switch" => |switch_statement| return .{ .@"switch" = (try mc.checkSwitch(statement.span, switch_statement, false)).* },
            .yield => |value| return mc.checkYield(statement.span, value),
            .empty, .assert => return .{ .block = &.{} },
            .invalid => return error.CheckError,
            .synchronized => |sync| {
                _ = try mc.checkExpression(sync.lock);
                return .{ .block = try mc.checkStatements(sync.body.statements) };
            },
            .local_type => return mc.fail(statement.span, "local classes aren't supported yet", .{}),
        }
    }

    fn isThrowable(mc: *MethodChecker, t: Type) bool {
        const throwable = mc.c.findClassByQualifiedName("java.lang.Throwable") orelse return false;
        return t == .null or mc.c.isSubtype(t, .{ .class = throwable });
    }

    fn checkLocal(mc: *MethodChecker, local: ast.Local) Error![]const tir.Stmt {
        const inferred = isVar(mc.c, mc.class, local.type);
        const base: ?Type = if (inferred) null else try mc.c.resolveType(mc.class, local.type);
        var inits: std.ArrayList(tir.Stmt) = .empty;
        for (local.declarators) |declarator| {
            const declared: ?Type = if (base) |known| try mc.c.arrayOf(known, declarator.dims) else null;
            const value: ?*const tir.Expr = if (declarator.init) |init| try mc.checkInitializer(init, declared) else null;
            const local_type = declared orelse blk: {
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

    fn checkInitializer(mc: *MethodChecker, init: *const ast.Expr, expected: ?Type) Error!*const tir.Expr {
        if (init.kind == .array_initializer) {
            const target = expected orelse return mc.fail(init.span, "array initializer needs an explicit target type", .{});
            return mc.checkArrayLiteral(init.span, target, init.kind.array_initializer);
        }
        return mc.checkExpression(init);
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

    fn checkCondition(mc: *MethodChecker, condition: *const ast.Expr) Error!*const tir.Expr {
        const value = try mc.checkExpression(condition);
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
        if (iterable.type != .array) return mc.fail(loop.iterable.span, "for-each over {s} isn't supported yet (arrays only)", .{try mc.typeName(iterable.type)});
        const element_type = iterable.type.array.*;
        const array_local = try mc.hiddenLocal(iterable.type);
        const index_local = try mc.hiddenLocal(.int);
        const array_ref = try mc.makeExpr(span, iterable.type, .{ .local = array_local });
        const index_ref = try mc.makeExpr(span, .int, .{ .local = index_local });
        const length = try mc.makeExpr(span, .int, .{ .array_length = array_ref });
        const condition = try mc.makeExpr(span, .boolean, .{ .binary = .{ .op = .less, .operand_type = .int, .lhs = index_ref, .rhs = length } });
        const update = try mc.makeExpr(span, .int, .{ .increment = .{ .target = .{ .local = index_local }, .delta = 1, .prefix = true } });
        const declared = if (isVar(mc.c, mc.class, loop.type)) element_type else try mc.c.resolveType(mc.class, loop.type);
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
        return try mc.coerce(try mc.checkInitializer(returned, mc.return_type), mc.return_type);
    }

    fn checkTry(mc: *MethodChecker, span: ast.Span, try_statement: ast.Try) Error!tir.Stmt {
        if (try_statement.resources.len > 0) return mc.fail(span, "try-with-resources isn't supported yet", .{});
        const body = try mc.checkStatements(try_statement.body.statements);
        var catches: std.ArrayList(tir.Catch) = .empty;
        for (try_statement.catches) |catch_clause| {
            const scope_mark = mc.scope.items.len;
            defer mc.scope.shrinkRetainingCapacity(scope_mark);
            const caught = try mc.c.arena.alloc(Type, catch_clause.types.len);
            for (catch_clause.types, caught) |syntax, *slot| {
                slot.* = try mc.c.resolveType(mc.class, syntax);
                if (!mc.isThrowable(slot.*)) return mc.fail(syntax.span, "incompatible types: {s} cannot be converted to Throwable", .{try mc.typeName(slot.*)});
            }
            var local_type = caught[0];
            for (caught[1..]) |other| local_type = mc.c.commonSupertype(local_type, other);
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

    fn checkYield(mc: *MethodChecker, span: ast.Span, value: *const ast.Expr) Error!tir.Stmt {
        var index = mc.jumps.items.len;
        while (index > 0) {
            index -= 1;
            const jump = mc.jumps.items[index];
            if (jump.kind != .switch_expression) continue;
            const yielded = try mc.create(tir.Yield{ .target = jump.target, .value = try mc.checkExpression(value) });
            try jump.yields.?.append(mc.c.arena, yielded);
            return .{ .yield = yielded };
        }
        return mc.fail(span, "yield outside of switch expression", .{});
    }

    fn checkSwitch(mc: *MethodChecker, span: ast.Span, switch_syntax: ast.Switch, is_expression: bool) Error!*const tir.Switch {
        const selector = try mc.checkExpression(switch_syntax.selector);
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
        });
        defer _ = mc.jumps.pop();

        const scope_mark = mc.scope.items.len;
        defer mc.scope.shrinkRetainingCapacity(scope_mark);
        var cases: std.ArrayList(tir.Case) = .empty;
        for (switch_syntax.cases) |case| {
            const case_mark = mc.scope.items.len;
            var labels: std.ArrayList(tir.CaseLabel) = .empty;
            for (case.labels) |label| try labels.append(mc.c.arena, try mc.checkCaseLabel(kind, selector.type, label));
            const guard: ?*const tir.Expr = if (case.guard) |guard| try mc.checkCondition(guard) else null;
            const body: []const tir.Stmt = if (case.arrow) blk: {
                const statement = case.body[0];
                if (is_expression and statement.kind == .expr) {
                    const yielded = try mc.create(tir.Yield{ .target = target, .value = try mc.checkExpression(statement.kind.expr) });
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
            var result_type = yields.items[0].value.type;
            for (yields.items[1..]) |yielded| {
                const other = yielded.value.type;
                result_type = if (result_type.eql(other))
                    result_type
                else if (result_type.isNumeric() and other.isNumeric())
                    Type.binaryPromoted(result_type, other)
                else if (result_type == .null)
                    other
                else if (other == .null)
                    result_type
                else if (result_type.isReference() and other.isReference())
                    mc.c.commonSupertype(result_type, other)
                else
                    return mc.fail(yielded.value.span, "incompatible types in switch expression: {s} and {s}", .{ try mc.typeName(result_type), try mc.typeName(other) });
            }
            for (yields.items) |yielded| yielded.value = try mc.coerce(yielded.value, result_type);
            result = try mc.hiddenLocal(result_type);
        }
        return mc.create(tir.Switch{ .target = target, .selector = promoted, .kind = kind, .cases = cases.items, .result = result });
    }

    fn checkCaseLabel(mc: *MethodChecker, kind: tir.SwitchKind, selector_type: Type, label: ast.Label) Error!tir.CaseLabel {
        switch (label) {
            .default => return .default,
            .pattern => |pattern| {
                if (kind == .integral) return mc.fail(pattern.span, "patterns on primitive switches aren't supported", .{});
                const binding = switch (pattern.kind) {
                    .binding => |binding| binding,
                    else => return mc.fail(pattern.span, "record patterns aren't supported yet", .{}),
                };
                const tested = try mc.c.resolveType(mc.class, binding.type);
                if (!mc.c.castable(selector_type, tested)) return mc.fail(pattern.span, "incompatible types: {s} cannot be converted to {s}", .{ try mc.typeName(selector_type), try mc.typeName(tested) });
                const local = if (std.mem.eql(u8, binding.name.text, "_")) null else try mc.declareLocal(binding.name.text, tested);
                return .{ .type_test = .{ .type = tested, .binding = local } };
            },
            .expr => |value| {
                if (value.kind == .literal and value.kind.literal.kind == .null) return .null;
                if (value.kind == .name and selector_type == .class and mc.c.classes.items[selector_type.class].special == .enumeration) {
                    const field_id = mc.c.findField(selector_type.class, value.kind.name.text) orelse
                        return mc.fail(value.span, "an enum switch case label must be the unqualified name of an enumeration constant", .{});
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

    fn constantValue(mc: *MethodChecker, value: *const tir.Expr) ?tir.Constant {
        switch (value.kind) {
            .constant => |constant| return constant,
            .static_field => |field_id| {
                if (!mc.c.field_final.items[field_id]) return null;
                const init = mc.c.field_inits.items[field_id] orelse return null;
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
                });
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

    fn checkFieldInit(mc: *MethodChecker, field_id: tir.FieldId, init: *const ast.Expr) Error!*const tir.Expr {
        const field = mc.c.fields.items[field_id];
        const value = try mc.coerce(try mc.checkInitializer(init, field.type), field.type);
        const target: tir.Target = if (field.static)
            .{ .static_field = field_id }
        else
            .{ .field = .{ .object = try mc.thisExpr(init.span), .field = field_id } };
        return mc.makeExpr(init.span, field.type, .{ .assign = .{ .target = target, .value = value } });
    }

    fn appendInstanceInitializers(mc: *MethodChecker, statements: *std.ArrayList(tir.Stmt)) Allocator.Error!void {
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

    fn implicitSuperCall(mc: *MethodChecker, span: ast.Span) Error!?*const tir.Expr {
        const super_id = mc.c.classes.items[mc.class].superclass orelse return null;
        if (super_id == types.object_id) return null;
        if (mc.c.classes.items[mc.class].special == .enumeration) return mc.invokeConstructor(span, super_id, try mc.enumHiddenArguments(span));
        return mc.invokeConstructor(span, super_id, &.{});
    }

    fn enumHiddenArguments(mc: *MethodChecker, span: ast.Span) Allocator.Error![]*const tir.Expr {
        const hidden = try mc.c.arena.alloc(*const tir.Expr, 2);
        hidden[0] = try mc.makeExpr(span, string_type, .{ .local = 1 });
        hidden[1] = try mc.makeExpr(span, .int, .{ .local = 2 });
        return hidden;
    }

    fn appendComponentAssignments(mc: *MethodChecker, statements: *std.ArrayList(tir.Stmt), params: []const ast.Param) Allocator.Error!void {
        for (params, 0..) |param, index| {
            const field_id = mc.c.findField(mc.class, param.name.text) orelse continue;
            const field = mc.c.fields.items[field_id];
            const local: tir.LocalId = @intCast(index + 1);
            const value = try mc.makeExpr(param.name.span, field.type, .{ .local = local });
            const object = try mc.makeExpr(param.name.span, .{ .class = mc.class }, .{ .local = 0 });
            try statements.append(mc.c.arena, .{ .expr = try mc.makeExpr(param.name.span, field.type, .{ .assign = .{
                .target = .{ .field = .{ .object = object, .field = field_id } },
                .value = value,
            } }) });
        }
    }

    fn checkConstructorCall(mc: *MethodChecker, span: ast.Span, call: ast.Expr.ConstructorCall) Error!?*const tir.Expr {
        if (call.qualifier != null) return mc.fail(span, "qualified constructor calls aren't supported yet", .{});
        const target_class = switch (call.kind) {
            .this => mc.class,
            .super => mc.c.classes.items[mc.class].superclass orelse return null,
        };
        var arguments = try mc.checkArguments(call.arguments);
        if (target_class == types.object_id and arguments.len == 0) return null;
        if (call.kind == .this and mc.c.classes.items[mc.class].special == .enumeration) {
            arguments = try std.mem.concat(mc.c.arena, *const tir.Expr, &.{ try mc.enumHiddenArguments(span), arguments });
        }
        return mc.invokeConstructor(span, target_class, arguments);
    }

    fn invokeConstructor(mc: *MethodChecker, span: ast.Span, class: ClassId, arguments: []*const tir.Expr) Error!*const tir.Expr {
        const constructor = try mc.resolveConstructor(span, class, arguments);
        return mc.makeExpr(span, .void, .{ .call = .{
            .method = constructor,
            .dispatch = .special,
            .receiver = try mc.thisExpr(span),
            .arguments = arguments,
        } });
    }

    fn resolveConstructor(mc: *MethodChecker, span: ast.Span, class: ClassId, arguments: []*const tir.Expr) Error!tir.MethodId {
        var candidates: std.ArrayList(tir.MethodId) = .empty;
        for (mc.c.classes.items[class].methods.items) |method_id| {
            if (mc.c.methods.items[method_id].kind == .constructor) try candidates.append(mc.c.arena, method_id);
        }
        const chosen = try mc.selectMethod(span, candidates.items, arguments) orelse
            return mc.fail(span, "no suitable constructor found for {s}({s})", .{ mc.c.classes.items[class].name, try mc.argumentTypes(arguments) });
        try mc.convertArguments(arguments, mc.c.methods.items[chosen].params);
        return chosen;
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
        var current: ?ClassId = mc.class;
        var lexical_depth: usize = 0;
        while (current) |id| : ({
            current = mc.c.classes.items[id].enclosing;
            lexical_depth += 1;
        }) {
            if (mc.c.findField(id, name)) |field_id| {
                const field = mc.c.fields.items[field_id];
                if (field.static) return .{ .value = try mc.makeExpr(span, field.type, .{ .static_field = field_id }) };
                if (lexical_depth > 0) return mc.fail(span, "non-static variable {s} cannot be referenced from a static context", .{name});
                const object = try mc.thisExpr(span);
                return .{ .value = try mc.makeExpr(span, field.type, .{ .field = .{ .object = object, .field = field_id } }) };
            }
        }
        if (mc.c.findClass(mc.class, name)) |id| return .{ .class = id };
        return .{ .package = name };
    }

    fn resolveMember(mc: *MethodChecker, span: ast.Span, target: Operand, name: []const u8) Error!Operand {
        switch (target) {
            .class => |id| {
                if (mc.c.findNested(id, name)) |nested| return .{ .class = nested };
                const field_id = mc.c.findField(id, name) orelse
                    return mc.fail(span, "cannot find symbol: {s}.{s}", .{ mc.c.classes.items[id].name, name });
                const field = mc.c.fields.items[field_id];
                if (!field.static) return mc.fail(span, "non-static variable {s} cannot be referenced from a static context", .{name});
                return .{ .value = try mc.makeExpr(span, field.type, .{ .static_field = field_id }) };
            },
            .package => |package| {
                const qualified = try std.fmt.allocPrint(mc.c.arena, "{s}.{s}", .{ package, name });
                if (mc.c.findClassByQualifiedName(qualified)) |id| return .{ .class = id };
                return .{ .package = qualified };
            },
            .value => |object| {
                if (object.type == .array and std.mem.eql(u8, name, "length")) {
                    return .{ .value = try mc.makeExpr(span, .int, .{ .array_length = object }) };
                }
                if (object.type != .class) return mc.fail(span, "cannot find symbol: {s} on {s}", .{ name, try mc.typeName(object.type) });
                const field_id = mc.c.findField(object.type.class, name) orelse
                    return mc.fail(span, "cannot find symbol: {s}.{s}", .{ mc.c.classes.items[object.type.class].name, name });
                const field = mc.c.fields.items[field_id];
                if (field.static) return .{ .value = try mc.makeExpr(span, field.type, .{ .static_field = field_id }) };
                return .{ .value = try mc.makeExpr(span, field.type, .{ .field = .{ .object = object, .field = field_id } }) };
            },
        }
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
            .this => |qualifier| {
                if (qualifier != null) return mc.fail(span, "qualified this isn't supported yet", .{});
                return mc.thisExpr(span);
            },
            .new => |new| return mc.checkNew(span, new),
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
                const checked = try mc.checkSwitch(span, switch_syntax, true);
                return mc.makeExpr(span, mc.locals.items[checked.result.?].type, .{ .switch_value = checked });
            },
            .array_initializer => return mc.fail(span, "array initializer needs an explicit target type", .{}),
            .constructor_call => return mc.fail(span, "call to {s}() must be the first statement in a constructor", .{@tagName(value.kind.constructor_call.kind)}),
            .name, .field => unreachable,
            else => return mc.fail(span, "{s} expressions aren't supported yet", .{@tagName(value.kind)}),
        }
    }

    fn convertIndex(mc: *MethodChecker, position: *const tir.Expr) Error!*const tir.Expr {
        if (!position.type.isIntegral() or position.type == .long) {
            return mc.fail(position.span, "incompatible types: {s} cannot be converted to int", .{try mc.typeName(position.type)});
        }
        return mc.convert(position, .int);
    }

    fn checkNew(mc: *MethodChecker, span: ast.Span, new: ast.Expr.New) Error!*const tir.Expr {
        if (new.outer != null) return mc.fail(span, "qualified instance creation isn't supported yet", .{});
        if (new.body != null) return mc.fail(span, "anonymous classes aren't supported yet", .{});
        const created = try mc.c.resolveType(mc.class, new.type);
        if (created != .class) return mc.fail(span, "cannot instantiate {s}", .{try mc.typeName(created)});
        const class = mc.c.classes.items[created.class];
        if (class.abstract) return mc.fail(span, "{s} is abstract; cannot be instantiated", .{class.name});
        if (created.class == types.string_id) return mc.fail(span, "cannot instantiate {s} yet", .{class.name});
        const arguments = try mc.checkArguments(new.arguments);
        const constructor = try mc.resolveConstructor(span, created.class, arguments);
        return mc.makeExpr(span, created, .{ .new_object = .{ .class = created.class, .constructor = constructor, .arguments = arguments } });
    }

    fn checkNewArray(mc: *MethodChecker, span: ast.Span, new: ast.Expr.NewArray) Error!*const tir.Expr {
        const element = try mc.c.resolveType(mc.class, new.element);
        const array_type = try mc.c.arrayOf(element, @intCast(new.dimensions.len + new.extra_dimensions));
        if (new.initializer) |elements| return mc.checkArrayLiteral(span, array_type, elements);
        const lengths = try mc.c.arena.alloc(*const tir.Expr, new.dimensions.len);
        for (new.dimensions, lengths) |dimension, *length| length.* = try mc.convertIndex(try mc.checkExpression(dimension));
        return mc.makeExpr(span, array_type, .{ .new_array = .{ .lengths = lengths } });
    }

    fn checkInstanceof(mc: *MethodChecker, span: ast.Span, test_expr: ast.Expr.InstanceOf) Error!*const tir.Expr {
        const operand = try mc.checkExpression(test_expr.operand);
        if (!operand.type.isReference()) return mc.fail(span, "unexpected type: required reference, found {s}", .{try mc.typeName(operand.type)});
        const tested_syntax, const binding_name = switch (test_expr.target) {
            .type => |syntax| .{ syntax, @as(?[]const u8, null) },
            .pattern => |pattern| switch (pattern.kind) {
                .binding => |binding| .{ binding.type, @as(?[]const u8, binding.name.text) },
                else => return mc.fail(span, "record patterns aren't supported yet", .{}),
            },
        };
        const tested = try mc.c.resolveType(mc.class, tested_syntax);
        if (!mc.c.castable(operand.type, tested)) return mc.fail(span, "incompatible types: {s} cannot be converted to {s}", .{ try mc.typeName(operand.type), try mc.typeName(tested) });
        const binding: ?tir.LocalId = if (binding_name) |name| try mc.declareLocal(name, tested) else null;
        return mc.makeExpr(span, .boolean, .{ .instanceof = .{ .operand = operand, .target = tested, .binding = binding } });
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
        const checked = try mc.checkExpression(value);
        return switch (checked.kind) {
            .local => |id| .{ .target = .{ .local = id }, .type = checked.type },
            .static_field => |id| .{ .target = .{ .static_field = id }, .type = checked.type },
            .field => |access| .{ .target = .{ .field = access }, .type = checked.type },
            .index => |index| .{ .target = .{ .index = index }, .type = checked.type },
            else => mc.fail(value.span, "unexpected type: required variable, found value", .{}),
        };
    }

    fn isString(t: Type) bool {
        return t == .class and t.class == types.string_id;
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
            if (!mc.c.castable(lhs.type, rhs.type) and lhs.type != .null and rhs.type != .null) return mc.badOperands(span, op, lhs, rhs);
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
            if (then.type.isReference() and otherwise.type.isReference()) break :blk mc.c.commonSupertype(then.type, otherwise.type);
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
        const target = try mc.c.resolveType(mc.class, cast.types[0]);
        const operand = try mc.checkExpression(cast.operand);
        if (target.isNumeric() and operand.type.isNumeric()) return mc.convert(operand, target);
        if (target == .boolean and operand.type == .boolean) return operand;
        if (target.isReference() and operand.type.isReference()) {
            if (mc.c.isSubtype(operand.type, target)) return operand;
            if (!mc.c.castable(operand.type, target)) return mc.fail(span, "incompatible types: {s} cannot be converted to {s}", .{ try mc.typeName(operand.type), try mc.typeName(target) });
            return mc.makeExpr(span, target, .{ .cast = operand });
        }
        return mc.fail(span, "incompatible types: {s} cannot be converted to {s}", .{ try mc.typeName(operand.type), try mc.typeName(target) });
    }

    fn checkArguments(mc: *MethodChecker, arguments: []const *const ast.Expr) Error![]*const tir.Expr {
        const checked = try mc.c.arena.alloc(*const tir.Expr, arguments.len);
        for (arguments, checked) |argument, *slot| slot.* = try mc.checkExpression(argument);
        return checked;
    }

    fn checkCall(mc: *MethodChecker, span: ast.Span, invocation: ast.Expr.Call) Error!*const tir.Expr {
        if (invocation.type_arguments.len > 0) return mc.fail(span, "explicit type arguments aren't supported yet", .{});
        var receiver: ?*const tir.Expr = null;
        var class = mc.class;
        var super_call = false;
        var search_enclosing = false;
        if (invocation.target) |target| {
            if (target.kind == .super) {
                if (target.kind.super != null) return mc.fail(span, "qualified super calls aren't supported yet", .{});
                receiver = try mc.thisExpr(target.span);
                class = mc.c.classes.items[mc.class].superclass orelse types.object_id;
                super_call = true;
            } else switch (try mc.checkOperand(target)) {
                .class => |id| class = id,
                .package => |name| return mc.fail(target.span, "cannot find symbol: {s}", .{name}),
                .value => |object| {
                    class = switch (object.type) {
                        .class => |id| id,
                        .array => types.object_id,
                        else => return mc.fail(target.span, "cannot call methods on {s}", .{try mc.typeName(object.type)}),
                    };
                    receiver = object;
                },
            }
        } else search_enclosing = true;
        const arguments = try mc.checkArguments(invocation.arguments);
        var method_id: tir.MethodId = undefined;
        var lexical_depth: usize = 0;
        var scope_class: ?ClassId = class;
        while (true) {
            const candidates = try mc.collectMethods(scope_class.?, invocation.name.text);
            if (try mc.selectMethod(span, candidates, arguments)) |chosen| {
                method_id = chosen;
                break;
            }
            if (search_enclosing) {
                scope_class = mc.c.classes.items[scope_class.?].enclosing;
                lexical_depth += 1;
                if (scope_class != null) continue;
            }
            return mc.fail(span, "no suitable method found for {s}({s})", .{ invocation.name.text, try mc.argumentTypes(arguments) });
        }
        const method = mc.c.methods.items[method_id];
        if (method.kind != .static and receiver == null) {
            if (lexical_depth > 0 or mc.static_context) {
                return mc.fail(span, "non-static method {s} cannot be referenced from a static context", .{method.name});
            }
            receiver = try mc.thisExpr(span);
        }
        if (super_call and method.abstract) return mc.fail(span, "abstract method {s} cannot be accessed directly", .{method.name});
        try mc.convertArguments(arguments, method.params);
        const dispatch: tir.Dispatch = if (method.kind == .static)
            .static
        else if (super_call or method.private)
            .special
        else if (mc.c.classes.items[method.owner].kind == .interface)
            .interface
        else
            .virtual;
        return mc.makeExpr(span, method.return_type, .{ .call = .{
            .method = method_id,
            .dispatch = dispatch,
            .receiver = if (method.kind == .static) null else receiver,
            .arguments = arguments,
        } });
    }

    fn collectMethods(mc: *MethodChecker, class: ClassId, name: []const u8) Allocator.Error![]const tir.MethodId {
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
                if (mc.hasOverride(found.items, method)) continue;
                try found.append(mc.c.arena, method_id);
            }
            for (mc.c.classes.items[id].interfaces.items) |iface| try mc.collectMethodsInto(iface, name, found);
        }
    }

    fn hasOverride(mc: *MethodChecker, found: []const tir.MethodId, method: tir.Method) bool {
        for (found) |existing_id| {
            const existing = mc.c.methods.items[existing_id];
            if (existing.params.len != method.params.len) continue;
            const same = for (existing.params, method.params) |a, b| {
                if (!a.eql(b)) break false;
            } else true;
            if (same) return true;
        }
        return false;
    }

    fn selectMethod(mc: *MethodChecker, span: ast.Span, candidates: []const tir.MethodId, arguments: []const *const tir.Expr) Error!?tir.MethodId {
        var applicable: std.ArrayList(tir.MethodId) = .empty;
        for (candidates) |method_id| {
            const method = mc.c.methods.items[method_id];
            if (method.params.len != arguments.len) continue;
            const fits = for (method.params, arguments) |param, argument| {
                if (!mc.c.invocationConvertible(argument.type, param)) break false;
            } else true;
            if (fits) try applicable.append(mc.c.arena, method_id);
        }
        if (applicable.items.len == 0) return null;
        for (applicable.items) |candidate| {
            const most_specific = for (applicable.items) |other| {
                if (other != candidate and !mc.isMoreSpecific(candidate, other)) break false;
            } else true;
            if (most_specific) return candidate;
        }
        return mc.fail(span, "reference to {s} is ambiguous", .{mc.c.methods.items[applicable.items[0]].name});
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

    fn convertArguments(mc: *MethodChecker, arguments: []*const tir.Expr, params: []const Type) Allocator.Error!void {
        for (arguments, params) |*argument, param| {
            if (param.isPrimitive()) argument.* = try mc.convert(argument.*, param);
        }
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
            if (foldConversion(value.kind.constant, target)) |constant| return mc.makeExpr(value.span, target, .{ .constant = constant });
        }
        return mc.makeExpr(value.span, target, .{ .convert = value });
    }
};

fn declaresMethod(decl: *const ast.TypeDecl, name: []const u8, param_count: usize) bool {
    for (decl.members) |member| {
        if (member == .method and std.mem.eql(u8, member.method.name.text, name) and member.method.params.len == param_count) return true;
    }
    return false;
}

fn isVar(c: *const Checker, context: ClassId, syntax: ast.Type) bool {
    return syntax.kind == .named and syntax.kind.named.len == 1 and
        std.mem.eql(u8, syntax.kind.named[0].name.text, "var") and c.findClass(context, "var") == null;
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

fn sameTypes(a: []const Type, b: []const Type) bool {
    if (a.len != b.len) return false;
    for (a, b) |left, right| if (!left.eql(right)) return false;
    return true;
}

fn checkWithLibrary(arena: Allocator, user_source: ?[]const u8, scope: Scope) !Result {
    var sources: std.ArrayList(Source) = .empty;
    for (library.files) |file| {
        const parsed = try parser.parse(arena, file.source);
        try std.testing.expectEqual(0, parsed.diagnostics.len);
        try sources.append(arena, .{ .path = file.path, .unit = parsed.unit, .library = true });
    }
    if (user_source) |text| try sources.append(arena, .{ .path = "Main.java", .unit = (try parser.parse(arena, text)).unit });
    return check(arena, sources.items, scope);
}

fn findMethod(program: tir.Program, class_name: []const u8, method_name: []const u8, params: []const Type) tir.Method {
    for (program.methods) |method| {
        const owner = program.classes[method.owner].binary_name;
        if (std.mem.eql(u8, owner, class_name) and std.mem.eql(u8, method.name, method_name) and sameTypes(method.params, params)) return method;
    }
    std.debug.panic("no method {s}.{s}", .{ class_name, method_name });
}

test "library bodies are checked only when user code can reach them" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const result = try checkWithLibrary(arena_state.allocator(), "class Main { public static void main(String[] args) { System.out.println(1); } }", .reachable_library);
    try std.testing.expectEqual(0, result.diagnostics.len);
    try std.testing.expect(findMethod(result.program, "java.io.PrintStream", "println", &.{.int}).body == .code);
    try std.testing.expect(findMethod(result.program, "java.io.PrintStream", "print", &.{.int}).body == .code);
    try std.testing.expect(findMethod(result.program, "java.io.PrintStream", "println", &.{.double}).body == .unchecked);
    try std.testing.expect(findMethod(result.program, "java.lang.Math", "abs", &.{.int}).body == .unchecked);
    try std.testing.expect(findMethod(result.program, "java.lang.Throwable", "toString", &.{}).body == .code);
}

test "the whole class library checks without errors" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const result = try checkWithLibrary(arena_state.allocator(), null, .whole_library);
    for (result.diagnostics) |diagnostic| std.debug.print("{s}: {s}\n", .{ diagnostic.path, diagnostic.message });
    try std.testing.expectEqual(0, result.diagnostics.len);
}
