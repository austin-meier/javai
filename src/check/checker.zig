const std = @import("std");
const ast = @import("../syntax/ast.zig");
const comptime_eval = @import("comptime.zig");
const library = @import("../library.zig");
const generics = @import("generics.zig");
const lexer = @import("../syntax/lexer.zig");
const nullness = @import("nullness.zig");
const parser = @import("../syntax/parser.zig");
const precompiled = @import("../precompiled.zig");
const sexpr = @import("../syntax/sexpr.zig");
const signatures = @import("signatures.zig");
const sources_module = @import("../sources.zig");
const tir = @import("tir.zig");
const types = @import("types.zig");
const inference_module = @import("inference.zig");
const method_module = @import("method.zig");

const Allocator = std.mem.Allocator;
const Type = types.Type;
const ClassId = types.ClassId;
const TypeVar = types.TypeVar;
const Substitution = generics.Substitution;

pub const MethodChecker = method_module.MethodChecker;
pub const Operand = method_module.Operand;
pub const variableNamed = method_module.variableNamed;
pub const declaresMethod = method_module.declaresMethod;
pub const isVar = method_module.isVar;
const Inference = inference_module.Inference;

pub const Diagnostic = struct {
    path: []const u8,
    message: []const u8,
    span: ast.Span,
};

pub const Source = struct {
    path: []const u8,
    unit: ast.CompilationUnit,
    library: bool = false,
    text: []const u8 = "",
    trusted: bool = false,
    dependency: bool = false,
};

pub const Result = struct {
    program: tir.Program,
    main: ?tir.MethodId,
    diagnostics: []const Diagnostic,
    sources: []const Source = &.{},
    library_vars: []const ?*TypeVar = &.{},

    pub fn textOf(result: Result, path: []const u8) []const u8 {
        for (result.sources) |source| if (std.mem.eql(u8, source.path, path)) return source.text;
        return library.sourceOf(path);
    }
};

pub const Scope = enum { reachable_library, whole_library, whole_program };

pub fn check(arena: Allocator, io: std.Io, sources: []const Source, scope: Scope, roots: ?*sources_module.Roots) Allocator.Error!Result {
    var checker: Checker = .{ .arena = arena, .io = io, .roots = roots };
    if (comptime precompiled.signatures) try checker.reserveLibrary();
    checker.settling = true;
    for (library.runtime_classes) |name| _ = try checker.loadLibrary(library.find(name).?);
    for (sources) |source| {
        try checker.declareSource(source);
        try checker.loadMentionedPackages(source.text);
        try checker.sources.append(arena, source);
    }
    if (scope == .whole_program) if (roots) |known| for (try known.packageNames()) |package| try checker.loadPackage(package);
    if (scope == .whole_library) for (0..library.classes.len) |position| {
        _ = try checker.loadLibrary(position);
    };
    checker.settling = false;
    try checker.settle();
    checker.requireCoreClasses();
    const declared_count = checker.classes.items.len;
    var next: ClassId = 0;
    while (next < if (scope == .whole_library) checker.classes.items.len else declared_count) : (next += 1) {
        const class = checker.classes.items[next];
        if (!class.local and (scope == .whole_library or !class.library)) try checker.checkClass(next);
    }
    try checker.reachRuntimeRoots();
    try checker.drainReachable();

    const classes = try checker.snapshotClasses();
    if (checker.diagnostics.items.len == 0) try checker.checkNullness(classes);
    std.mem.sort(Diagnostic, checker.diagnostics.items, {}, diagnosticBefore);
    return .{
        .program = .{ .classes = classes, .methods = checker.methods.items, .fields = checker.fields.items },
        .main = if (sources.len > 0) checker.findMain(sources[0].path) else null,
        .diagnostics = checker.diagnostics.items,
        .sources = checker.sources.items,
        .library_vars = checker.var_slots,
    };
}

pub const Error = error{ CheckError, OutOfMemory };

const box_names = [_]struct { []const u8, []const u8 }{
    .{ "boolean", "java.lang.Boolean" },
    .{ "byte", "java.lang.Byte" },
    .{ "short", "java.lang.Short" },
    .{ "char", "java.lang.Character" },
    .{ "int", "java.lang.Integer" },
    .{ "long", "java.lang.Long" },
    .{ "float", "java.lang.Float" },
    .{ "double", "java.lang.Double" },
};

fn primitiveNamed(name: []const u8) Type {
    inline for (.{ "boolean", "byte", "short", "char", "int", "long", "float", "double" }) |tag| {
        if (std.mem.eql(u8, name, tag)) return @unionInit(Type, tag, {});
    }
    unreachable;
}

pub const object_type: Type = Type.of(types.object_id);
pub const string_type: Type = Type.of(types.string_id);

const MemberDecl = union(enum) {
    none,
    method: *const ast.Method,
    constructor: *const ast.Constructor,
    default_constructor,
};

pub const Special = enum { none, enumeration, record };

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
    lambda: ?tir.Lambda = null,
    supertypes: enum { unresolved, resolving, resolved } = .unresolved,
    imports: []const ImportedName = &.{},
    static_imports: []const ImportedName = &.{},
    source_text: []const u8 = "",
    closure: ?*Closure = null,
    anonymous_count: u32 = 0,
    lambda_count: u32 = 0,
    outer_param_count: usize = 0,
    unit: ?u32 = null,
    var_types: []const tir.VarType = &.{},
    superset: bool = false,
    trusted: bool = false,
    dependency: bool = false,
    null_marked: bool = false,
    access: tir.Access = .public,
    type_params: []const *const TypeVar = &.{},
    origin: ?ClassId = null,
    pattern: []const ?Type = &.{},
    fixed_vars: []const *const TypeVar = &.{},
    local: bool = false,
    super_type: ?Type = null,
    interface_types: std.ArrayList(Type) = .empty,
    implementations: std.ArrayList(tir.Implementation) = .empty,
    methods: std.ArrayList(tir.MethodId) = .empty,
    fields: std.ArrayList(tir.FieldId) = .empty,
    static_init: ?tir.MethodId = null,
};

pub const Closure = struct {
    outer: ?ClassId = null,
    outer_field: ?tir.FieldId = null,
    captures: std.ArrayList(Capture) = .empty,
    lambda: bool = false,

    pub fn hiddenCount(closure: *const Closure) usize {
        return @intFromBool(closure.outer != null) + closure.captures.items.len;
    }
};

pub const Capture = struct {
    owner: ?*MethodChecker,
    local: tir.LocalId,
    field: tir.FieldId,
    value: ?*const tir.Expr = null,
};

pub const LocalFlags = struct {
    initialized: bool = true,
    assignments: u32 = 0,
    captured_at: ?ast.Span = null,
    captured_by_lambda: bool = false,
    type_var: bool = false,
};

pub const Cover = union(enum) {
    any,
    type: Type,
    record: struct { class: ClassId, parts: []const Cover },
    constant: tir.FieldId,
};

pub const CheckedPattern = struct {
    condition: ?*const tir.Expr,
    cover: Cover,
};

const Unavailable = struct {
    class: ClassId,
    name: []const u8,
    reason: []const u8,
};

const MethodSpecialization = struct {
    origin: tir.MethodId,
    pattern: []const ?Type,
    method: tir.MethodId,
};

const base_packages = [_]ImportedName{
    .{ .package = "java.util", .name = null },
    .{ .package = "java.util.function", .name = null },
    .{ .package = "java.io", .name = null },
};

pub const ImportedName = struct {
    package: []const u8,
    name: ?[]const u8,
};

pub const Checker = struct {
    arena: Allocator,
    io: std.Io,
    roots: ?*sources_module.Roots = null,
    sources: std.ArrayList(Source) = .empty,
    marked_packages: std.StringHashMapUnmanaged(bool) = .empty,
    checked_classes: std.AutoHashMapUnmanaged(ClassId, void) = .empty,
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
    overrides_reached: std.AutoHashMapUnmanaged(tir.MethodId, void) = .empty,
    classes_by_name: std.StringHashMapUnmanaged(std.ArrayList(ClassId)) = .empty,
    named_through: usize = 0,
    reached_classes: std.AutoHashMapUnmanaged(ClassId, void) = .empty,
    pending_methods: std.ArrayList(tir.MethodId) = .empty,
    pending_classes: std.ArrayList(ClassId) = .empty,
    pending_specialized: std.ArrayList(ClassId) = .empty,
    boxes: [box_names.len]?ClassId = @splat(null),
    type_scope: ?*MethodChecker = null,
    loaded: [library.classes.len]?ClassId = @splat(null),
    var_slots: []?*TypeVar = &.{},
    prelowered_classes: u32 = 0,
    prelowered_methods: u32 = 0,
    records_reaches: bool = false,
    recording: ?*std.ArrayList(signatures.Reach) = null,
    method_reaches: std.AutoHashMapUnmanaged(tir.MethodId, std.ArrayList(signatures.Reach)) = .empty,
    class_reaches: std.AutoHashMapUnmanaged(ClassId, std.ArrayList(signatures.Reach)) = .empty,
    follows_library_calls: bool = false,
    pending_replays: std.ArrayList(u32) = .empty,
    unattached: []?signatures.Unit = &.{},
    unsettled: std.ArrayList(ClassId) = .empty,
    settling: bool = false,
    specialized_classes: std.ArrayList(ClassId) = .empty,
    specialized_methods: std.ArrayList(MethodSpecialization) = .empty,
    method_fixed_vars: std.AutoHashMapUnmanaged(tir.MethodId, []const *const TypeVar) = .empty,
    specialization: ?[]const u8 = null,
    uses_comptime: bool = false,
    unavailable: std.ArrayList(Unavailable) = .empty,
    versions: std.ArrayList(comptime_eval.Version) = .empty,
    version_notes: std.AutoHashMapUnmanaged(tir.MethodId, []const u8) = .empty,
    checking: std.AutoHashMapUnmanaged(tir.MethodId, void) = .empty,
    static_inits: std.AutoHashMapUnmanaged(ClassId, void) = .empty,
    field_codes: std.AutoHashMapUnmanaged(tir.FieldId, tir.Code) = .empty,
    field_values: std.AutoHashMapUnmanaged(tir.FieldId, *const tir.Expr) = .empty,
    fields_in_progress: std.AutoHashMapUnmanaged(tir.FieldId, void) = .empty,
    dependence: std.AutoHashMapUnmanaged(tir.MethodId, comptime_eval.Dependence) = .empty,
    dependence_revisits: usize = 0,
    resolving_dependence: bool = false,
    probe: ?*comptime_eval.Probe = null,
    current_version: ?tir.MethodId = null,
    call_sites: std.AutoHashMapUnmanaged(tir.MethodId, comptime_eval.CallSite) = .empty,

    fn loadLibrary(c: *Checker, position: usize) Allocator.Error!ClassId {
        if (c.loaded[position]) |id| return id;
        if (comptime precompiled.signatures) return c.materialize(position);
        const class = library.classes[position];
        const id: ClassId = @intCast(c.classes.items.len);
        c.loaded[position] = id;
        const unit = if (comptime precompiled.trees) try precompiled.unit(c.arena, position) else blk: {
            const parsed = try parser.parse(c.arena, class.source);
            if (parsed.diagnostics.len > 0) std.debug.panic("{s} failed to parse: {s}", .{ class.path, parsed.diagnostics[0].message });
            break :blk parsed.unit;
        };
        try c.declareSource(.{ .path = class.path, .unit = unit, .library = true, .text = class.source });
        if (c.classes.items.len == id or !std.mem.eql(u8, c.classes.items[id].binary_name, class.name)) {
            std.debug.panic("{s} must declare {s} first", .{ class.path, class.name });
        }
        for (box_names, &c.boxes) |names, *slot| if (std.mem.eql(u8, names[1], class.name)) {
            slot.* = id;
        };
        if (comptime_eval.isOwnPackage(c.classes.items[id].package)) try c.loadMentionedPackages(class.source);
        try c.settle();
        return id;
    }

    pub fn declareLibrary(c: *Checker) Allocator.Error!void {
        c.settling = true;
        for (library.runtime_classes) |name| _ = try c.loadLibrary(library.find(name).?);
        c.settling = false;
        try c.settle();
        for (0..library.classes.len) |position| _ = try c.loadLibrary(position);
        c.requireCoreClasses();
    }

    fn reserveLibrary(c: *Checker) Allocator.Error!void {
        const header = precompiled.signatureHeader();
        try c.classes.appendNTimes(c.arena, .{ .name = "", .binary_name = "", .package = "", .kind = .class, .abstract = false, .superclass = null, .enclosing = null, .source_path = null, .decl = null, .members = &.{}, .implicit = false, .library = true, .supertypes = .resolved }, header.classes);
        try c.methods.appendNTimes(c.arena, .{ .name = "", .owner = 0, .kind = .static, .abstract = false, .private = true, .params = &.{}, .return_type = .void, .body = .unchecked, .span = .{ .start = 0, .end = 0 } }, header.methods);
        try c.method_decls.appendNTimes(c.arena, .none, header.methods);
        try c.fields.appendNTimes(c.arena, .{ .name = "", .owner = 0, .type = .void, .static = true, .span = .{ .start = 0, .end = 0 } }, header.fields);
        try c.field_inits.appendNTimes(c.arena, null, header.fields);
        try c.field_members.appendNTimes(c.arena, null, header.fields);
        try c.field_final.appendNTimes(c.arena, false, header.fields);
        c.var_slots = try c.arena.alloc(?*TypeVar, header.vars);
        @memset(c.var_slots, null);
        c.unattached = try c.arena.alloc(?signatures.Unit, library.classes.len);
        @memset(c.unattached, null);
        c.named_through = header.classes;
        if (comptime precompiled.image) {
            c.prelowered_classes = header.classes;
            c.prelowered_methods = header.methods;
        }
    }

    fn materialize(c: *Checker, position: usize) Allocator.Error!ClassId {
        const class = library.classes[position];
        const unit = try precompiled.signatureUnit(c.arena, c.var_slots, position);
        const first = unit.classes[0].id;
        c.loaded[position] = first;
        for (unit.classes) |sig| c.classes.items[sig.id] = try c.builderFrom(sig, class);
        for (unit.methods) |sig| c.methods.items[sig.id] = methodFrom(sig);
        for (unit.fields) |sig| {
            c.fields.items[sig.id] = sig.field;
            c.field_members.items[sig.id] = if (sig.member) |index| index else null;
            c.field_final.items[sig.id] = sig.final;
        }
        c.unattached[position] = unit;
        if (comptime_eval.isOwnPackage(c.classes.items[first].package) or std.mem.indexOf(u8, class.source, "comptime") != null) try c.ensureTrees(first);
        if (std.mem.startsWith(u8, class.path, "javai:javai/") or std.mem.startsWith(u8, class.path, "javai:org/junit/")) c.uses_comptime = true;
        for (box_names, &c.boxes) |names, *slot| if (std.mem.eql(u8, names[1], class.name)) {
            slot.* = first;
        };
        for (unit.classes) |sig| try c.indexClass(sig.id);
        for (unit.needs) |need| _ = try c.loadLibrary(need);
        if (comptime_eval.isOwnPackage(c.classes.items[first].package)) try c.loadMentionedPackages(class.source);
        for (unit.classes) |sig| try c.reachInheritedCalls(sig.id);
        return first;
    }

    fn builderFrom(c: *Checker, sig: signatures.Class, class: library.Class) Allocator.Error!ClassBuilder {
        const closure: ?*Closure = if (sig.closure) |given| blk: {
            const made = try c.arena.create(Closure);
            made.* = .{ .outer = given.outer, .outer_field = given.field };
            break :blk made;
        } else null;
        return .{
            .special = sig.special,
            .name = sig.name,
            .binary_name = sig.binary_name,
            .package = sig.package,
            .kind = sig.kind,
            .abstract = sig.abstract,
            .superclass = sig.superclass,
            .enclosing = sig.enclosing,
            .source_path = class.path,
            .decl = null,
            .members = &.{},
            .unit = @intCast(library.find(class.name).?),
            .implicit = sig.implicit,
            .library = true,
            .interfaces = listOf(ClassId, sig.interfaces),
            .supertypes = .resolved,
            .imports = sig.imports,
            .static_imports = sig.static_imports,
            .source_text = class.source,
            .closure = closure,
            .outer_param_count = sig.outer_param_count,
            .superset = sig.superset,
            .trusted = sig.trusted,
            .null_marked = sig.null_marked,
            .access = sig.access,
            .type_params = sig.type_params,
            .local = sig.local,
            .super_type = sig.super_type,
            .interface_types = listOf(Type, sig.interface_types),
            .implementations = listOf(tir.Implementation, sig.implementations),
            .methods = listOf(tir.MethodId, sig.methods),
            .fields = listOf(tir.FieldId, sig.fields),
        };
    }

    fn methodFrom(sig: signatures.Method) tir.Method {
        return .{
            .name = sig.name,
            .owner = sig.owner,
            .kind = sig.kind,
            .abstract = sig.abstract,
            .private = sig.private,
            .params = sig.params,
            .return_type = sig.return_type,
            .body = if (sig.native) .native else .unchecked,
            .span = sig.span,
            .type_params = sig.type_params,
            .overrides = sig.overrides,
            .return_nullness = sig.return_nullness,
            .param_nullness = sig.param_nullness,
            .variadic = sig.variadic,
            .generated = sig.generated,
            .access = sig.access,
        };
    }

    pub fn ensureTrees(c: *Checker, id: ClassId) Allocator.Error!void {
        const position = c.classes.items[id].unit orelse return;
        const unit = c.unattached[position] orelse return;
        c.unattached[position] = null;
        try c.attachTrees(position, unit);
    }

    pub fn declOf(c: *Checker, id: ClassId) Allocator.Error!?*const ast.TypeDecl {
        try c.ensureTrees(id);
        return c.classes.items[id].decl;
    }

    pub fn membersOf(c: *Checker, id: ClassId) Allocator.Error![]const ast.Member {
        try c.ensureTrees(id);
        return c.classes.items[id].members;
    }

    pub fn methodDecl(c: *Checker, method_id: tir.MethodId) Allocator.Error!MemberDecl {
        try c.ensureTrees(c.methods.items[method_id].owner);
        return c.method_decls.items[method_id];
    }

    pub fn fieldInit(c: *Checker, field_id: tir.FieldId) Allocator.Error!?*const ast.Expr {
        try c.ensureTrees(c.fields.items[field_id].owner);
        return c.field_inits.items[field_id];
    }

    fn attachTrees(c: *Checker, position: usize, unit: signatures.Unit) Allocator.Error!void {
        const tree = try precompiled.unit(c.arena, position);
        var next: usize = 0;
        for (tree.members) |member| if (member == .type) try c.attachType(member.type, unit.classes, &next);
        for (unit.methods) |sig| {
            const members = c.classes.items[sig.owner].members;
            c.method_decls.items[sig.id] = switch (sig.link) {
                .none => .none,
                .default_constructor => .default_constructor,
                .method => |index| .{ .method = &members[index].method },
                .constructor => |index| .{ .constructor = &members[index].constructor },
            };
        }
        for (unit.fields) |sig| {
            const members = c.classes.items[sig.field.owner].members;
            c.field_inits.items[sig.id] = if (sig.member) |index| members[index].field.declarators[sig.declarator].init else null;
        }
    }

    fn attachType(c: *Checker, decl: *const ast.TypeDecl, sigs: []const signatures.Class, next: *usize) Allocator.Error!void {
        const sig = sigs[next.*];
        next.* += 1;
        const builder = &c.classes.items[sig.id];
        builder.decl = decl;
        builder.members = switch (sig.special) {
            .none => decl.members,
            .enumeration => try c.enumMembers(decl, sig.binary_name),
            .record => try c.recordMembers(decl),
        };
        for (decl.members) |member| if (member == .type) try c.attachType(member.type, sigs, next);
    }

    pub const ExportedSignatures = struct {
        units: []const []const u8,
        var_ids: std.AutoHashMapUnmanaged(*const TypeVar, u32),
    };

    pub fn exportSignatures(c: *Checker) (Allocator.Error || error{SharedNode})!ExportedSignatures {
        const arena = c.arena;
        const unit_of_class = try arena.alloc(u32, c.classes.items.len);
        for (c.classes.items, unit_of_class) |builder, *unit| {
            unit.* = for (library.classes, 0..) |class, position| {
                if (std.mem.eql(u8, class.path, builder.source_path.?)) break @intCast(position);
            } else unreachable;
        }
        var var_ids: std.AutoHashMapUnmanaged(*const TypeVar, u32) = .empty;
        const units = try arena.alloc([]const u8, library.classes.len);
        for (units, 0..) |*bytes, position| {
            var walker: SignatureWalker = .{ .arena = arena, .unit_of_class = unit_of_class, .position = @intCast(position), .var_ids = &var_ids };
            var classes: std.ArrayList(signatures.Class) = .empty;
            var methods: std.ArrayList(signatures.Method) = .empty;
            var fields: std.ArrayList(signatures.Field) = .empty;
            for (c.classes.items, unit_of_class, 0..) |builder, unit, id| {
                if (unit != position) continue;
                try classes.append(arena, try c.classSignature(@intCast(id), &walker));
                for (builder.methods.items) |method_id| try methods.append(arena, try c.methodSignature(method_id, &walker));
                for (builder.fields.items) |field_id| try fields.append(arena, try c.fieldSignature(field_id, &walker));
            }
            const vars = try arena.alloc(signatures.Var, walker.vars.items.len);
            for (walker.vars.items, vars) |variable, *slot| slot.* = .{ .id = var_ids.get(variable).?, .name = variable.name, .bounds = variable.bounds, .fixed = variable.fixed };
            bytes.* = try signatures.encodeUnit(arena, &var_ids, .{ .classes = classes.items, .methods = methods.items, .fields = fields.items, .vars = vars, .needs = walker.needs.items });
        }
        return .{ .units = units, .var_ids = var_ids };
    }

    pub fn checkLibraryBodies(c: *Checker) Allocator.Error!void {
        var id: usize = 0;
        while (id < c.classes.items.len) : (id += 1) try c.checkClass(@intCast(id));
        try c.drainReachable();
    }

    fn classSignature(c: *Checker, id: ClassId, walker: *SignatureWalker) Allocator.Error!signatures.Class {
        const builder = c.classes.items[id];
        for ([_]?ClassId{ builder.superclass, builder.enclosing }) |related| if (related) |known| try walker.class(known);
        for (builder.interfaces.items) |iface| try walker.class(iface);
        for (builder.type_params) |variable| try signatures.walkType(.{ .type_var = variable }, walker);
        if (builder.super_type) |super| try signatures.walkType(super, walker);
        for (builder.interface_types.items) |iface| try signatures.walkType(iface, walker);
        for (builder.implementations.items) |entry| {
            try walker.class(c.methods.items[entry.interface_method].owner);
            try walker.class(c.methods.items[entry.method].owner);
        }
        const closure: ?signatures.Closure = if (builder.closure) |given| .{ .outer = given.outer, .field = given.outer_field } else null;
        if (builder.closure) |given| if (given.outer) |outer| try walker.class(outer);
        return .{
            .id = id,
            .special = builder.special,
            .name = builder.name,
            .binary_name = builder.binary_name,
            .package = builder.package,
            .kind = builder.kind,
            .abstract = builder.abstract,
            .superclass = builder.superclass,
            .enclosing = builder.enclosing,
            .implicit = builder.implicit,
            .interfaces = builder.interfaces.items,
            .imports = builder.imports,
            .static_imports = builder.static_imports,
            .closure = closure,
            .outer_param_count = @intCast(builder.outer_param_count),
            .superset = builder.superset,
            .trusted = builder.trusted,
            .null_marked = builder.null_marked,
            .access = builder.access,
            .type_params = builder.type_params,
            .local = builder.local,
            .super_type = builder.super_type,
            .interface_types = builder.interface_types.items,
            .implementations = builder.implementations.items,
            .methods = builder.methods.items,
            .fields = builder.fields.items,
        };
    }

    fn methodSignature(c: *Checker, id: tir.MethodId, walker: *SignatureWalker) Allocator.Error!signatures.Method {
        const method = c.methods.items[id];
        for (method.params) |param| try signatures.walkType(param, walker);
        try signatures.walkType(method.return_type, walker);
        for (method.type_params) |variable| try signatures.walkType(.{ .type_var = variable }, walker);
        for (method.overrides) |overridden| try walker.class(c.methods.items[overridden].owner);
        const members = c.classes.items[method.owner].members;
        const link: signatures.Link = switch (c.method_decls.items[id]) {
            .none => .none,
            .default_constructor => .default_constructor,
            .method => |decl| .{ .method = memberIndex(members, decl) },
            .constructor => |decl| .{ .constructor = memberIndex(members, decl) },
        };
        std.debug.assert(method.body != .code);
        return .{
            .id = id,
            .name = method.name,
            .owner = method.owner,
            .kind = method.kind,
            .abstract = method.abstract,
            .private = method.private,
            .params = method.params,
            .return_type = method.return_type,
            .native = method.body == .native,
            .span = method.span,
            .type_params = method.type_params,
            .overrides = method.overrides,
            .return_nullness = method.return_nullness,
            .param_nullness = method.param_nullness,
            .variadic = method.variadic,
            .generated = method.generated,
            .access = method.access,
            .link = link,
        };
    }

    fn fieldSignature(c: *Checker, id: tir.FieldId, walker: *SignatureWalker) Allocator.Error!signatures.Field {
        const field = c.fields.items[id];
        try signatures.walkType(field.type, walker);
        const member = c.field_members.items[id];
        const declarator: u32 = if (member) |index| for (c.classes.items[field.owner].members[index].field.declarators, 0..) |given, at| {
            if (std.mem.eql(u8, given.name.text, field.name)) break @intCast(at);
        } else unreachable else 0;
        return .{ .id = id, .field = field, .member = if (member) |index| @intCast(index) else null, .declarator = declarator, .final = c.field_final.items[id] };
    }

    fn loadFile(c: *Checker, package: []const u8, file: *sources_module.File) Allocator.Error!void {
        if (file.loaded) return;
        file.loaded = true;
        for (c.sources.items) |known| if (std.mem.eql(u8, known.path, file.path)) return;
        const text = try c.roots.?.text(file) orelse return c.note(file.path, .{ .start = 0, .end = 0 }, "can't read this file", .{});
        const parsed = try parser.parse(c.arena, text);
        const source: Source = .{ .path = file.path, .unit = parsed.unit, .text = text, .library = file.dependency, .dependency = file.dependency };
        try c.sources.append(c.arena, source);
        for (parsed.diagnostics) |diagnostic| try c.note(file.path, diagnostic.span, "{s}", .{diagnostic.message});
        const declared = if (parsed.unit.package) |given| try joinNames(c.arena, given.name.parts) else "";
        if (!std.mem.eql(u8, declared, package)) {
            const at: ast.Span = if (parsed.unit.package) |given| given.name.parts[0].span else .{ .start = 0, .end = 0 };
            return c.note(file.path, at, "this file is in the folder for package {s}, but says it's in {s}", .{ packageLabel(package), packageLabel(declared) });
        }
        const first: ClassId = @intCast(c.classes.items.len);
        if (file.dependency) try c.followLibraryCalls();
        try c.declareSource(source);
        if (!file.dependency) for (first..c.classes.items.len) |id| try c.pending_specialized.append(c.arena, @intCast(id));
        for (parsed.unit.members) |member| if (member == .type and member.type.modifiers.flags.public and !std.mem.eql(u8, member.type.name.text, file.name)) {
            try c.note(file.path, member.type.name.span, "{s} is public, so it belongs in a file called {s}.java", .{ member.type.name.text, member.type.name.text });
        };
        try c.loadMentionedPackages(text);
        try c.settle();
    }

    fn loadPackage(c: *Checker, package: []const u8) Allocator.Error!void {
        const known = try c.roots.?.package(package);
        if (known.complete) return;
        known.complete = true;
        for (known.files) |*file| if (file != known.info and !file.dependency) try c.loadFile(package, file);
    }

    fn provided(c: *Checker, package: []const u8, name: []const u8) Allocator.Error!bool {
        return library.find(try std.fmt.allocPrint(c.arena, "{s}.{s}", .{ package, name })) != null;
    }

    fn loadFromRoots(c: *Checker, package: []const u8, name: []const u8) Allocator.Error!bool {
        const roots = c.roots orelse return false;
        if (std.mem.startsWith(u8, package, "java.")) return false;
        const known = try roots.package(package);
        var found = false;
        for (known.files) |*file| {
            if (!std.mem.eql(u8, file.name, name) or file.loaded) continue;
            if (file.dependency and (found or try c.provided(package, name))) continue;
            try c.loadFile(package, file);
            found = true;
        }
        return found;
    }

    fn packageMarked(c: *Checker, package: []const u8) Allocator.Error!bool {
        const roots = c.roots orelse return false;
        if (c.marked_packages.get(package)) |known| return known;
        const info = (try roots.package(package)).info;
        const text = if (info) |file| try roots.text(file) else null;
        const marked = if (text) |source| blk: {
            const unit = (try parser.parse(c.arena, source)).unit;
            break :blk if (unit.package) |declared| nullMarking(declared.annotations) orelse false else false;
        } else false;
        try c.marked_packages.put(c.arena, package, marked);
        return marked;
    }

    fn loadMentionedPackages(c: *Checker, text: []const u8) Allocator.Error!void {
        if (std.mem.indexOf(u8, text, "javai.") == null and std.mem.indexOf(u8, text, "org.junit.") == null) return;
        for (library.classes, 0..) |class, position| {
            const package = class.name[0..std.mem.lastIndexOfScalar(u8, class.name, '.').?];
            if (comptime_eval.isOwnPackage(package) and std.mem.indexOf(u8, text, package) != null) _ = try c.loadLibrary(position);
        }
    }

    fn settle(c: *Checker) Allocator.Error!void {
        if (c.settling) return;
        c.settling = true;
        defer c.settling = false;
        const saved_scope = c.type_scope;
        c.type_scope = null;
        defer c.type_scope = saved_scope;
        const saved_specialization = c.specialization;
        c.specialization = null;
        defer c.specialization = saved_specialization;
        while (c.unsettled.items.len > 0) try c.settleRound();
    }

    fn settleRound(c: *Checker) Allocator.Error!void {
        var supertypes: usize = 0;
        var members: usize = 0;
        while (true) {
            while (supertypes < c.unsettled.items.len) : (supertypes += 1) try c.resolveSupertypes(c.unsettled.items[supertypes]);
            if (members == c.unsettled.items.len) break;
            try c.declareMembers(c.unsettled.items[members]);
            members += 1;
        }
        const settled = c.unsettled.items;
        c.unsettled = .empty;
        for (settled) |id| try c.linkOverrides(id);
        for (settled) |id| try c.reachInheritedCalls(id);
    }

    fn reachInheritedCalls(c: *Checker, id: ClassId) Allocator.Error!void {
        const builder = c.classes.items[id];
        if (!builder.library) return;
        for (builder.methods.items) |method_id| {
            const reached = for (c.methods.items[method_id].overrides) |overridden| {
                if (c.reached_methods.contains(overridden)) break true;
            } else false;
            if (reached) try c.reachMethod(method_id);
        }
        for (builder.implementations.items) |entry| {
            if (c.reached_methods.contains(entry.interface_method)) try c.reachMethod(entry.method);
        }
    }

    pub fn note(c: *Checker, path: []const u8, span: ast.Span, comptime format: []const u8, args: anytype) Allocator.Error!void {
        const plain = try std.fmt.allocPrint(c.arena, format, args);
        const message = if (c.specialization) |context| blk: {
            if (c.alreadyNoted(path, span)) return;
            break :blk try std.fmt.allocPrint(c.arena, "{s} (with {s})", .{ plain, context });
        } else plain;
        try c.diagnostics.append(c.arena, .{ .path = path, .message = message, .span = span });
    }

    pub fn typeName(c: *Checker, t: Type) Allocator.Error![]const u8 {
        return switch (t) {
            .class => |class_type| {
                const name = c.classes.items[c.originOf(class_type.id)].name;
                const args = try c.expandArgs(class_type);
                if (args.len == 0) return name;
                var text: std.ArrayList(u8) = .empty;
                try text.print(c.arena, "{s}<", .{name});
                for (args, 0..) |arg, index| {
                    try text.print(c.arena, "{s}{s}", .{ if (index > 0) "," else "", try c.typeName(arg) });
                }
                try text.append(c.arena, '>');
                return text.items;
            },
            .array => |element| std.fmt.allocPrint(c.arena, "{s}[]", .{try c.typeName(element.*)}),
            .type_var => |variable| variable.name,
            .wildcard => |wildcard| switch (wildcard.kind) {
                .unbounded => "?",
                .extends => std.fmt.allocPrint(c.arena, "? extends {s}", .{try c.typeName(wildcard.bound)}),
                .super => std.fmt.allocPrint(c.arena, "? super {s}", .{try c.typeName(wildcard.bound)}),
            },
            .null => "<null>",
            else => @tagName(t),
        };
    }

    fn declareTypeParams(c: *Checker, params: []const ast.TypeParam) Allocator.Error![]const *const TypeVar {
        const vars = try c.arena.alloc(*const TypeVar, params.len);
        for (params, vars) |param, *slot| {
            const variable = try c.arena.create(TypeVar);
            variable.* = .{ .name = param.name.text };
            slot.* = variable;
        }
        return vars;
    }

    fn resolveBounds(c: *Checker, context: ClassId, method_vars: []const *const TypeVar, params: []const ast.TypeParam, vars: []const *const TypeVar) Allocator.Error!void {
        for (vars) |variable| {
            const param = for (params) |candidate| {
                if (std.mem.eql(u8, candidate.name.text, variable.name)) break candidate;
            } else continue;
            const bounds = try c.arena.alloc(Type, param.bounds.len);
            for (param.bounds, bounds) |syntax, *slot| {
                slot.* = c.resolveTypeIn(context, method_vars, syntax) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.CheckError => object_type,
                };
            }
            @constCast(variable).bounds = bounds;
        }
    }

    pub fn originOf(c: *const Checker, id: ClassId) ClassId {
        return c.classes.items[id].origin orelse id;
    }

    pub fn expandArgs(c: *Checker, class: types.ClassType) Allocator.Error![]const Type {
        const pattern = c.classes.items[class.id].pattern;
        if (pattern.len == 0) return class.args;
        const expanded = try c.arena.alloc(Type, pattern.len);
        var next: usize = 0;
        for (pattern, expanded) |fixed, *slot| {
            if (fixed) |primitive| {
                slot.* = primitive;
            } else if (next < class.args.len) {
                slot.* = class.args[next];
                next += 1;
            } else slot.* = object_type;
        }
        return expanded;
    }

    pub fn genericType(c: *Checker, id: ClassId, args: []const Type) Allocator.Error!Type {
        const direct: types.ClassType = .{ .id = id, .args = args };
        for (args) |arg| {
            if (arg.isPrimitive()) break;
        } else return .{ .class = direct };
        const origin = c.originOf(id);
        const expanded = try c.expandArgs(direct);
        if (c.classes.items[origin].local) {
            const boxed = try c.arena.alloc(Type, expanded.len);
            for (expanded, boxed) |arg, *slot| slot.* = (try c.boxedType(arg)) orelse arg;
            try c.note(c.pathOf(origin), (try c.declOf(origin)).?.name.span, "primitive type arguments for the local class {s} aren't supported yet", .{c.classes.items[origin].name});
            return .{ .class = .{ .id = origin, .args = boxed } };
        }
        const pattern = try primitivePattern(c.arena, expanded);
        const specialized = for (c.specialized_classes.items) |candidate| {
            const builder = c.classes.items[candidate];
            if (builder.origin == origin and samePattern(builder.pattern, pattern)) break candidate;
        } else try c.specializeClass(origin, expanded, pattern);
        return .{ .class = .{ .id = specialized, .args = try referenceArgs(c.arena, expanded) } };
    }

    fn specializeClass(c: *Checker, origin: ClassId, args: []const Type, pattern: []const ?Type) Allocator.Error!ClassId {
        try c.ensureTrees(origin);
        const generic = c.classes.items[origin];
        const inherited = generic.outer_param_count;
        const outer: ?ClassId = if (generic.closure) |closure| blk: {
            break :blk (try c.genericType(closure.outer.?, args[0..inherited])).class.id;
        } else null;
        const params = try c.specializedVars(generic.type_params[inherited..], pattern[inherited..]);
        const suffix = try c.patternText(pattern);
        const id: ClassId = @intCast(c.classes.items.len);
        var builder: ClassBuilder = .{
            .special = generic.special,
            .name = try std.fmt.allocPrint(c.arena, "{s}{s}", .{ generic.name, suffix }),
            .binary_name = try std.fmt.allocPrint(c.arena, "{s}{s}", .{ generic.binary_name, suffix }),
            .package = generic.package,
            .kind = generic.kind,
            .abstract = generic.abstract,
            .superclass = types.object_id,
            .enclosing = outer orelse generic.enclosing,
            .source_path = generic.source_path,
            .decl = generic.decl,
            .members = generic.members,
            .implicit = generic.implicit,
            .library = generic.library,
            .dependency = generic.dependency,
            .imports = generic.imports,
            .static_imports = generic.static_imports,
            .source_text = generic.source_text,
            .superset = generic.superset,
            .null_marked = generic.null_marked,
            .access = generic.access,
            .origin = origin,
            .pattern = pattern,
            .type_params = params.open,
            .fixed_vars = params.fixed,
        };
        if (outer) |outer_id| {
            const closure = try c.arena.create(Closure);
            closure.* = .{ .outer = outer_id };
            const enclosing = c.classes.items[outer_id];
            builder.closure = closure;
            builder.outer_param_count = enclosing.type_params.len;
            builder.type_params = try std.mem.concat(c.arena, *const TypeVar, &.{ enclosing.type_params, params.open });
            builder.fixed_vars = try std.mem.concat(c.arena, *const TypeVar, &.{ params.fixed, enclosing.fixed_vars });
        }
        try c.classes.append(c.arena, builder);
        try c.specialized_classes.append(c.arena, id);
        try c.unsettled.append(c.arena, id);
        if (!builder.library) try c.pending_specialized.append(c.arena, id);
        try c.settle();
        return id;
    }

    const SpecializedVars = struct {
        open: []const *const TypeVar,
        fixed: []const *const TypeVar,
    };

    fn specializedVars(c: *Checker, vars: []const *const TypeVar, pattern: []const ?Type) Allocator.Error!SpecializedVars {
        var open: std.ArrayList(*const TypeVar) = .empty;
        var fixed: std.ArrayList(*const TypeVar) = .empty;
        for (vars, pattern) |original, primitive| {
            const variable = try c.arena.create(TypeVar);
            variable.* = .{ .name = original.name, .fixed = primitive };
            try (if (primitive == null) &open else &fixed).append(c.arena, variable);
        }
        return .{ .open = open.items, .fixed = fixed.items };
    }

    fn patternText(c: *Checker, pattern: []const ?Type) Allocator.Error![]const u8 {
        var text: std.ArrayList(u8) = .empty;
        for (pattern, 0..) |primitive, index| {
            try text.print(c.arena, "{s}{s}", .{ if (index == 0) "<" else ",", if (primitive) |t| try c.typeName(t) else "?" });
        }
        try text.append(c.arena, '>');
        return text.items;
    }

    pub fn specializeMethod(c: *Checker, origin: tir.MethodId, pattern: []const ?Type) Allocator.Error!tir.MethodId {
        for (c.specialized_methods.items) |entry| {
            if (entry.origin == origin and samePattern(entry.pattern, pattern)) return entry.method;
        }
        const generic = c.methods.items[origin];
        const syntax = (try c.methodDecl(origin)).method;
        const vars = try c.specializedVars(generic.type_params, pattern);
        const names = try std.mem.concat(c.arena, *const TypeVar, &.{ vars.open, vars.fixed });
        try c.resolveBounds(generic.owner, names, syntax.type_params, vars.open);
        var method = generic;
        method.name = try std.fmt.allocPrint(c.arena, "{s}{s}", .{ generic.name, try c.patternText(pattern) });
        method.type_params = vars.open;
        method.params = c.resolveParams(generic.owner, names, syntax.params) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CheckError => generic.params,
        };
        method.return_type = c.resolveDeclared(generic.owner, names, syntax.modifiers, syntax.return_type) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CheckError => generic.return_type,
        };
        if (method.body == .code) method.body = .unchecked;
        method.overrides = &.{};
        const id: tir.MethodId = @intCast(c.methods.items.len);
        try c.addMethod(generic.owner, method, try c.methodDecl(origin));
        try c.method_fixed_vars.put(c.arena, id, vars.fixed);
        try c.specialized_methods.append(c.arena, .{ .origin = origin, .pattern = pattern, .method = id });
        const overrides = try c.arena.alloc(tir.MethodId, generic.overrides.len);
        for (generic.overrides, overrides) |overridden, *slot| slot.* = try c.specializeMethod(overridden, pattern);
        c.methods.items[id].overrides = overrides;
        for (0..c.methods.items.len) |candidate| {
            if (std.mem.indexOfScalar(tir.MethodId, c.methods.items[candidate].overrides, origin) == null) continue;
            _ = try c.specializeMethod(@intCast(candidate), pattern);
        }
        for (0..c.classes.items.len) |class_id| try c.specializeImplementations(@intCast(class_id), origin, id, pattern);
        if (!c.classes.items[generic.owner].library) try c.pending_methods.append(c.arena, id);
        return id;
    }

    fn specializeImplementations(c: *Checker, class_id: ClassId, origin: tir.MethodId, specialized: tir.MethodId, pattern: []const ?Type) Allocator.Error!void {
        const implementations = c.classes.items[class_id].implementations.items;
        const implementation = for (implementations) |entry| {
            if (entry.interface_method == origin) break entry.method;
        } else return;
        for (implementations) |entry| if (entry.interface_method == specialized) return;
        const method = try c.specializeMethod(implementation, pattern);
        try c.classes.items[class_id].implementations.append(c.arena, .{ .interface_method = specialized, .method = method });
    }

    fn inheritMethodSpecializations(c: *Checker, id: ClassId) Allocator.Error!void {
        for (0..c.specialized_methods.items.len) |index| {
            const entry = c.specialized_methods.items[index];
            for (0..c.classes.items[id].methods.items.len) |position| {
                const method_id = c.classes.items[id].methods.items[position];
                if (std.mem.indexOfScalar(tir.MethodId, c.methods.items[method_id].overrides, entry.origin) == null) continue;
                _ = try c.specializeMethod(method_id, entry.pattern);
            }
            try c.specializeImplementations(id, entry.origin, entry.method, entry.pattern);
        }
    }

    fn describeFixed(c: *Checker, method_id: ?tir.MethodId, class_id: ClassId) Allocator.Error!?[]const u8 {
        const of_method = if (method_id) |id| c.method_fixed_vars.get(id) orelse &.{} else &.{};
        var text: std.ArrayList(u8) = .empty;
        for ([_][]const *const TypeVar{ of_method, c.classes.items[class_id].fixed_vars }) |vars| for (vars) |variable| {
            try text.print(c.arena, "{s}{s} = {s}", .{ if (text.items.len > 0) ", " else "", variable.name, try c.typeName(variable.fixed.?) });
        };
        if (method_id) |id| if (c.version_notes.get(id)) |values| try text.print(c.arena, "{s}{s}", .{ if (text.items.len > 0) ", " else "", values });
        if (method_id) |id| if (c.call_sites.get(id)) |site| try text.print(c.arena, ", called from {s}", .{site.line});
        return if (text.items.len > 0) text.items else null;
    }

    fn normalize(c: *Checker, t: Type) Allocator.Error!Type {
        return switch (t) {
            .class => |class| {
                if (class.args.len == 0) return t;
                const args = try c.arena.alloc(Type, class.args.len);
                for (class.args, args) |arg, *slot| slot.* = try c.normalize(arg);
                return c.genericType(class.id, args);
            },
            .array => |element| c.arrayOf(try c.normalize(element.*), 1),
            .wildcard => |wildcard| {
                if (wildcard.kind == .unbounded) return t;
                const replaced = try c.arena.create(types.Wildcard);
                replaced.* = .{ .kind = wildcard.kind, .bound = try c.normalize(wildcard.bound) };
                return .{ .wildcard = replaced };
            },
            else => t,
        };
    }

    pub fn substitute(c: *Checker, t: Type, s: Substitution) Allocator.Error!Type {
        const replaced = try generics.substitute(c.arena, t, s);
        return if (generics.hasPrimitiveArgument(replaced)) c.normalize(replaced) else replaced;
    }

    pub fn substituteAll(c: *Checker, list: []const Type, s: Substitution) Allocator.Error![]const Type {
        if (s.vars.len == 0) return list;
        const result = try c.arena.alloc(Type, list.len);
        for (list, result) |t, *slot| slot.* = try c.substitute(t, s);
        return result;
    }

    pub fn asGeneric(c: *Checker, t: Type, origin: ClassId) Allocator.Error!?types.ClassType {
        switch (t) {
            .class => |class| {
                if (c.originOf(class.id) == origin) return class;
                for (try c.ancestorsOf(class.id)) |ancestor| {
                    if (c.originOf(ancestor) == origin) return c.asSuper(t, ancestor);
                }
                return null;
            },
            .type_var => |variable| {
                for (variable.bounds) |bound| if (try c.asGeneric(bound, origin)) |found| return found;
                return null;
            },
            .wildcard => return c.asGeneric(generics.upperBound(t), origin),
            else => return null,
        }
    }

    fn primitiveView(c: *Checker, id: ClassId, origin: ClassId) Allocator.Error!?[]const Type {
        const this_type = try c.thisType(id);
        if (try c.asGeneric(this_type, origin)) |view| {
            const args = try c.expandArgs(view);
            for (args) |arg| if (arg.isPrimitive()) return args;
            return null;
        }
        for (try c.ancestorsOf(id)) |ancestor| {
            const view = try c.asSuper(this_type, ancestor) orelse continue;
            for (view.args) |arg| {
                if (arg != .class or c.originOf(arg.class.id) != origin) continue;
                const args = try c.expandArgs(arg.class);
                for (args) |nested| if (nested.isPrimitive()) return args;
            }
        }
        return null;
    }

    fn bindWildcards(c: *Checker, context: ClassId, id: ClassId, args: []const Type) Allocator.Error![]const Type {
        if (c.specialized_classes.items.len == 0) return args;
        for (args) |arg| {
            if (arg == .wildcard and arg.wildcard.kind == .unbounded) break;
        } else return args;
        var current: ?ClassId = context;
        while (current) |class_id| : (current = c.classes.items[class_id].enclosing) {
            const known = try c.primitiveView(class_id, id) orelse continue;
            if (known.len != args.len) continue;
            const bound = try c.arena.dupe(Type, args);
            for (bound, known) |*slot, arg| {
                if (slot.* == .wildcard and slot.wildcard.kind == .unbounded and arg.isPrimitive()) slot.* = arg;
            }
            return bound;
        }
        return args;
    }

    fn outerArgs(c: *Checker, context: ClassId, id: ClassId) Allocator.Error![]const Type {
        const class = c.classes.items[id];
        var current: ?ClassId = context;
        while (current) |class_id| : (current = c.classes.items[class_id].enclosing) {
            if (c.classes.items[class_id].origin != class.enclosing) continue;
            return c.expandArgs((try c.thisType(class_id)).class);
        }
        return generics.varTypes(c.arena, class.type_params[0..class.outer_param_count]);
    }

    pub fn resolveDeclared(c: *Checker, context: ClassId, names: []const *const TypeVar, modifiers: ast.Modifiers, syntax: ast.Type) Error!Type {
        return c.boxedWhenNullable(modifiers.annotations, syntax, try c.resolveTypeIn(context, names, syntax));
    }

    fn boxedWhenNullable(c: *Checker, annotations: []const ast.Annotation, syntax: ast.Type, resolved: Type) Allocator.Error!Type {
        if (!resolved.isPrimitive() or syntax.kind == .primitive or !annotationNamed(annotations, "Nullable")) return resolved;
        return (try c.boxedType(resolved)) orelse resolved;
    }

    pub fn looselyCompatible(c: *Checker, from: Type, to: Type) Allocator.Error!bool {
        if (from.isPrimitive() and to.isPrimitive()) return from.eql(to) or Type.widensTo(from, to);
        if (from.isPrimitive()) return c.isSubtype((try c.boxedType(from)) orelse return false, to);
        if (to.isPrimitive()) {
            const primitive = c.unboxedType(from) orelse return false;
            return primitive.eql(to) or Type.widensTo(primitive, to);
        }
        return c.isSubtype(from, to);
    }

    pub fn thisType(c: *Checker, id: ClassId) Allocator.Error!Type {
        const vars = c.classes.items[id].type_params;
        if (vars.len == 0) return Type.of(id);
        return .{ .class = .{ .id = id, .args = try generics.varTypes(c.arena, vars) } };
    }

    fn supertypesOf(c: *Checker, id: ClassId) Allocator.Error![]const Type {
        const builder = c.classes.items[id];
        var list: std.ArrayList(Type) = .empty;
        if (builder.super_type) |super| {
            try list.append(c.arena, super);
        } else if (builder.superclass) |super| try list.append(c.arena, Type.of(super));
        try list.appendSlice(c.arena, builder.interface_types.items);
        return list.items;
    }

    fn asSuper(c: *Checker, t: Type, target: ClassId) Allocator.Error!?types.ClassType {
        switch (t) {
            .class => |class| {
                if (class.id == target) return class;
                const s: Substitution = .{ .vars = c.classes.items[class.id].type_params, .args = class.args };
                for (try c.supertypesOf(class.id)) |super| {
                    if (try c.asSuper(try c.substitute(super, s), target)) |found| return found;
                }
                if (target == types.object_id) return .{ .id = types.object_id };
                return null;
            },
            .type_var => |variable| {
                for (variable.bounds) |bound| if (try c.asSuper(bound, target)) |found| return found;
                return if (target == types.object_id) .{ .id = types.object_id } else null;
            },
            .wildcard => return c.asSuper(generics.upperBound(t), target),
            .array, .null => return if (target == types.object_id) .{ .id = types.object_id } else null,
            else => return null,
        }
    }

    pub fn boxedType(c: *Checker, primitive: Type) Allocator.Error!?Type {
        for (box_names) |names| {
            if (std.mem.eql(u8, names[0], @tagName(primitive))) return Type.of(try c.loadLibrary(library.find(names[1]).?));
        }
        return null;
    }

    pub fn unboxedType(c: *const Checker, t: Type) ?Type {
        const id = t.classId() orelse return null;
        for (box_names, c.boxes) |names, box_id| {
            if (box_id == id) return primitiveNamed(names[0]);
        }
        return null;
    }

    pub fn receiverClass(c: *Checker, t: Type) Allocator.Error!?ClassId {
        return switch (t) {
            .class => |class| class.id,
            .array => types.object_id,
            .type_var, .wildcard => (try c.erasure(t)).classId(),
            else => null,
        };
    }

    pub fn expandVariadic(c: *Checker, method: tir.Method, count: usize) Allocator.Error!?[]const Type {
        if (!method.variadic or count + 1 < method.params.len) return null;
        const fixed_count = method.params.len - 1;
        const expanded = try c.arena.alloc(Type, count);
        @memcpy(expanded[0..fixed_count], method.params[0..fixed_count]);
        @memset(expanded[fixed_count..], method.params[fixed_count].array.*);
        return expanded;
    }

    pub fn findMethod(c: *const Checker, class: ClassId, name: []const u8, params: []const Type) ?tir.MethodId {
        for (c.classes.items[class].methods.items) |method_id| {
            const method = c.methods.items[method_id];
            if (std.mem.eql(u8, method.name, name) and sameTypes(method.params, params)) return method_id;
        }
        return null;
    }

    fn computeVarTypes(c: *Checker, id: ClassId) Allocator.Error!void {
        const this_type = try c.thisType(id);
        var entries: std.ArrayList(tir.VarType) = .empty;
        const classes = try std.mem.concat(c.arena, ClassId, &.{ &.{id}, try c.ancestorsOf(id) });
        for (classes) |ancestor| {
            const vars = c.classes.items[ancestor].type_params;
            if (vars.len == 0) continue;
            const view = try c.asSuper(this_type, ancestor) orelse continue;
            if (view.args.len != vars.len) continue;
            for (vars, view.args) |variable, arg| {
                const already = for (entries.items) |entry| {
                    if (entry.variable == variable) break true;
                } else false;
                if (!already) try entries.append(c.arena, .{ .variable = variable, .type = generics.upperBound(arg) });
            }
        }
        c.classes.items[id].var_types = entries.items;
    }

    fn checkNullness(c: *Checker, classes: []const tir.Class) Allocator.Error!void {
        const program: tir.Program = .{ .classes = classes, .methods = c.methods.items, .fields = c.fields.items };
        for (c.methods.items, c.method_decls.items, 0..) |method, decl, index| {
            const owner = c.classes.items[method.owner];
            if (owner.library or owner.origin != null or c.isPrimitiveVersion(@intCast(index))) continue;
            const code = switch (method.body) {
                .code => |code| code,
                else => continue,
            };
            const marked = switch (decl) {
                .method => |syntax| nullMarking(syntax.modifiers.annotations) orelse owner.null_marked,
                .constructor => |syntax| nullMarking(syntax.modifiers.annotations) orelse owner.null_marked,
                else => owner.null_marked,
            };
            for (try nullness.analyze(c.arena, program, method, code, marked)) |finding| {
                if (c.alreadyNoted(owner.source_path orelse "", finding.span)) continue;
                try c.diagnostics.append(c.arena, .{ .path = owner.source_path orelse "", .message = finding.message, .span = finding.span });
            }
        }
    }

    pub fn snapshotClasses(c: *Checker) Allocator.Error![]tir.Class {
        for (0..c.classes.items.len) |id| try c.computeVarTypes(@intCast(id));
        const classes = try c.arena.alloc(tir.Class, c.classes.items.len);
        for (c.classes.items, classes) |builder, *class| class.* = .{
            .name = builder.name,
            .binary_name = builder.binary_name,
            .package = builder.package,
            .kind = builder.kind,
            .abstract = builder.abstract,
            .superclass = builder.superclass,
            .interfaces = builder.interfaces.items,
            .source_path = builder.source_path,
            .source_text = builder.source_text,
            .library = builder.library,
            .methods = builder.methods.items,
            .fields = builder.fields.items,
            .static_init = builder.static_init,
            .type_params = builder.type_params,
            .implementations = builder.implementations.items,
            .origin = builder.origin,
            .lambda = builder.lambda,
            .var_types = builder.var_types,
        };
        return classes;
    }

    fn isPrimitiveVersion(c: *const Checker, method_id: tir.MethodId) bool {
        const fixed = c.method_fixed_vars.get(method_id) orelse return false;
        for (fixed) |variable| if (!variable.fixed.?.isPrimitive()) return false;
        return true;
    }

    pub fn alreadyNoted(c: *const Checker, path: []const u8, span: ast.Span) bool {
        for (c.diagnostics.items) |existing| {
            if (existing.span.start == span.start and std.mem.eql(u8, existing.path, path)) return true;
        }
        return false;
    }

    pub fn ancestorsOf(c: *Checker, id: ClassId) Allocator.Error![]const ClassId {
        var found: std.ArrayList(ClassId) = .empty;
        var index: usize = 0;
        try c.appendDirectSupertypes(id, &found);
        while (index < found.items.len) : (index += 1) try c.appendDirectSupertypes(found.items[index], &found);
        return found.items;
    }

    fn appendDirectSupertypes(c: *Checker, id: ClassId, found: *std.ArrayList(ClassId)) Allocator.Error!void {
        const builder = c.classes.items[id];
        if (builder.superclass) |super| try appendUniqueId(c.arena, found, super);
        for (builder.interfaces.items) |iface| try appendUniqueId(c.arena, found, iface);
        if (builder.kind == .interface) try appendUniqueId(c.arena, found, types.object_id);
    }

    pub fn linkOverrides(c: *Checker, id: ClassId) Allocator.Error!void {
        const this_type = try c.thisType(id);
        const ancestors = try c.ancestorsOf(id);
        for (c.classes.items[id].methods.items) |method_id| {
            const method = c.methods.items[method_id];
            if (method.kind != .instance or method.private) continue;
            var overrides: std.ArrayList(tir.MethodId) = .empty;
            for (ancestors) |ancestor| {
                const frame = try c.memberSubstitution(this_type, ancestor);
                for (c.classes.items[ancestor].methods.items) |candidate_id| {
                    if (try c.sameSignatureIn(method, .empty, candidate_id, frame)) try overrides.append(c.arena, candidate_id);
                }
            }
            c.methods.items[method_id].overrides = overrides.items;
            try c.checkOverrideReturns(id, this_type, method_id);
        }
        if (c.classes.items[id].kind == .interface) return c.inheritMethodSpecializations(id);
        for (ancestors) |iface| {
            if (c.classes.items[iface].kind != .interface) continue;
            const iface_frame = try c.memberSubstitution(this_type, iface);
            for (c.classes.items[iface].methods.items) |interface_method| {
                if (c.methods.items[interface_method].kind != .instance) continue;
                if (try c.implementationOf(id, this_type, interface_method, iface_frame)) |method_id| {
                    try c.classes.items[id].implementations.append(c.arena, .{ .interface_method = interface_method, .method = method_id });
                }
            }
        }
        try c.inheritMethodSpecializations(id);
    }

    fn checkOverrideReturns(c: *Checker, id: ClassId, this_type: Type, method_id: tir.MethodId) Allocator.Error!void {
        const method = c.methods.items[method_id];
        for (method.overrides) |overridden_id| {
            const overridden = c.methods.items[overridden_id];
            const expected = try c.substitute(overridden.return_type, try c.memberSubstitution(this_type, overridden.owner));
            if (method.return_type.eql(expected) or (method.return_type.isReference() and expected.isReference())) continue;
            return c.note(c.pathOf(id), method.span, "{s} cannot override {s} in {s}; return type {s} is not compatible with {s}", .{
                method.name, overridden.name, c.classes.items[overridden.owner].name, try c.typeName(method.return_type), try c.typeName(expected),
            });
        }
    }

    fn implementationOf(c: *Checker, id: ClassId, this_type: Type, interface_method: tir.MethodId, iface_frame: Substitution) Allocator.Error!?tir.MethodId {
        var current: ?ClassId = id;
        while (current) |class_id| : (current = c.classes.items[class_id].superclass) {
            const frame = try c.memberSubstitution(this_type, class_id);
            for (c.classes.items[class_id].methods.items) |method_id| {
                const method = c.methods.items[method_id];
                if (method.abstract) continue;
                if (try c.sameSignatureIn(method, frame, interface_method, iface_frame)) return method_id;
            }
        }
        return null;
    }

    fn sameSignatureIn(c: *Checker, method: tir.Method, method_frame: Substitution, candidate_id: tir.MethodId, candidate_frame: Substitution) Allocator.Error!bool {
        const candidate = c.methods.items[candidate_id];
        if (method.kind != .instance or candidate.kind != .instance or candidate.private or method.private) return false;
        if (!std.mem.eql(u8, method.name, candidate.name) or method.params.len != candidate.params.len) return false;
        if (method.type_params.len != candidate.type_params.len) return false;
        const renamed: Substitution = .{
            .vars = try std.mem.concat(c.arena, *const TypeVar, &.{ candidate_frame.vars, candidate.type_params }),
            .args = try std.mem.concat(c.arena, Type, &.{ candidate_frame.args, try generics.varTypes(c.arena, method.type_params) }),
        };
        for (method.params, candidate.params) |mine, theirs| {
            const left = try c.substitute(mine, method_frame);
            const right = try c.substitute(theirs, renamed);
            if (!left.eql(right)) return false;
        }
        return true;
    }

    pub fn memberSubstitution(c: *Checker, receiver: Type, owner: ClassId) Allocator.Error!Substitution {
        const vars = c.classes.items[owner].type_params;
        if (vars.len == 0) return .empty;
        const view = try c.asSuper(receiver, owner) orelse return .empty;
        if (view.args.len != vars.len) return .empty;
        return .{ .vars = vars, .args = view.args };
    }

    pub fn pathOf(c: *const Checker, id: ClassId) []const u8 {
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

    pub fn addMethod(c: *Checker, owner: ClassId, method: tir.Method, decl: MemberDecl) Allocator.Error!void {
        const id: tir.MethodId = @intCast(c.methods.items.len);
        try c.methods.append(c.arena, method);
        try c.method_decls.append(c.arena, decl);
        try c.classes.items[owner].methods.append(c.arena, id);
    }

    pub fn addField(c: *Checker, owner: ClassId, field: tir.Field, init: ?*const ast.Expr, member_index: ?usize, final: bool) Allocator.Error!void {
        const id: tir.FieldId = @intCast(c.fields.items.len);
        try c.fields.append(c.arena, field);
        try c.field_inits.append(c.arena, init);
        try c.field_members.append(c.arena, member_index);
        try c.field_final.append(c.arena, final);
        try c.classes.items[owner].fields.append(c.arena, id);
    }

    fn declareSource(c: *Checker, source: Source) Allocator.Error!void {
        if (std.mem.endsWith(u8, source.path, ".javai") or std.mem.startsWith(u8, source.path, "javai:javai/") or std.mem.startsWith(u8, source.path, "javai:org/junit/")) c.uses_comptime = true;
        const package = if (source.unit.package) |declared| try joinNames(c.arena, declared.name.parts) else "";
        const first_class = c.classes.items.len;
        const compact = for (source.unit.members) |member| {
            if (member != .type) break true;
        } else false;
        defer for (c.classes.items[first_class..], first_class..) |*builder, id| {
            builder.imports = c.importedNames(source.unit.imports, .single) catch &.{};
            builder.static_imports = c.importedNames(source.unit.imports, .static) catch &.{};
            if (compact) builder.imports = std.mem.concat(c.arena, ImportedName, &.{ builder.imports, &base_packages }) catch &.{};
            builder.source_text = source.text;
            builder.trusted = source.trusted;
            builder.dependency = source.dependency;
            builder.superset = (source.library and !source.dependency) or std.mem.endsWith(u8, source.path, ".javai");
            c.unsettled.append(c.arena, @intCast(id)) catch {};
        };
        var implicit_members: std.ArrayList(ast.Member) = .empty;
        for (source.unit.members) |member| switch (member) {
            .type => |decl| try c.declareType(decl, source, package, null, null),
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

    pub fn declareType(c: *Checker, decl: *const ast.TypeDecl, source: Source, package: []const u8, enclosing: ?ClassId, local_name: ?[]const u8) Allocator.Error!void {
        const kind: tir.ClassKind, const special: Special = switch (decl.kind) {
            .class => .{ .class, .none },
            .interface => .{ .interface, .none },
            .@"enum" => .{ .class, .enumeration },
            .record => .{ .class, .record },
            .annotation => return c.note(source.path, decl.name.span, "annotation declarations aren't supported yet", .{}),
        };
        const binary_name = if (local_name) |name|
            name
        else if (enclosing) |outer|
            try std.fmt.allocPrint(c.arena, "{s}${s}", .{ c.classes.items[outer].binary_name, decl.name.text })
        else if (package.len > 0)
            try std.fmt.allocPrint(c.arena, "{s}.{s}", .{ package, decl.name.text })
        else
            decl.name.text;
        if (enclosing == null and (!source.library or source.dependency)) if (try c.declaredTopLevel(package, decl.name.text)) |existing| {
            return c.note(source.path, decl.name.span, "{s} is already declared in {s}", .{ decl.name.text, c.pathOf(existing) });
        };
        const id: ClassId = @intCast(c.classes.items.len);
        const members = switch (special) {
            .none => decl.members,
            .enumeration => try c.enumMembers(decl, binary_name),
            .record => try c.recordMembers(decl),
        };
        try c.classes.append(c.arena, .{
            .special = special,
            .name = decl.name.text,
            .binary_name = binary_name,
            .package = package,
            .kind = kind,
            .abstract = kind == .interface or decl.modifiers.flags.abstract or (special == .enumeration and declaresAbstract(decl)),
            .superclass = if (id == types.object_id) null else types.object_id,
            .enclosing = enclosing,
            .source_path = source.path,
            .decl = decl,
            .members = members,
            .implicit = false,
            .library = source.library,
            .type_params = try c.declareTypeParams(decl.type_params),
        });
        c.classes.items[id].local = local_name != null;
        c.classes.items[id].access = if (local_name != null) .private else memberAccess(decl.modifiers.flags, enclosing != null and c.classes.items[enclosing.?].kind == .interface);
        const inherited_marking = if (enclosing) |outer| c.classes.items[outer].null_marked else (!source.library or source.dependency) and try c.packageMarked(package);
        c.classes.items[id].null_marked = nullMarking(decl.modifiers.annotations) orelse inherited_marking;
        const inner = local_name == null and enclosing != null and decl.kind == .class and !decl.modifiers.flags.static and
            c.classes.items[enclosing.?].kind != .interface;
        if (inner) {
            const closure = try c.arena.create(Closure);
            closure.* = .{ .outer = enclosing };
            const builder = &c.classes.items[id];
            builder.closure = closure;
            const inherited = c.classes.items[enclosing.?].type_params;
            builder.outer_param_count = inherited.len;
            builder.type_params = try std.mem.concat(c.arena, *const TypeVar, &.{ inherited, builder.type_params });
        }
        for (decl.members) |member| switch (member) {
            .type => |nested| try c.declareType(nested, source, package, id, null),
            else => {},
        };
    }

    fn generatedMembers(c: *Checker, class_name: []const u8, text: []const u8) Allocator.Error![]const ast.Member {
        const wrapped = try std.fmt.allocPrint(c.arena, "class {s} {{ {s} }}", .{ class_name, text });
        const result = try parser.parse(c.arena, wrapped);
        if (result.diagnostics.len > 0) std.debug.panic("generated member failed to parse: {s}\n{s}", .{ result.diagnostics[0].message, wrapped });
        const members = try c.arena.dupe(ast.Member, result.unit.members[0].type.members);
        for (members) |*member| switch (member.*) {
            .method => |*method| method.modifiers.flags.generated = true,
            .constructor => |*constructor| constructor.modifiers.flags.generated = true,
            else => {},
        };
        return members;
    }

    fn enumMembers(c: *Checker, decl: *const ast.TypeDecl, binary_name: []const u8) Allocator.Error![]const ast.Member {
        const arena = c.arena;
        const name = decl.name.text;
        const enum_type: ast.Type = .{ .span = decl.name.span, .kind = .{ .named = try arena.dupe(ast.Type.Segment, &.{.{ .name = decl.name, .arguments = null }}) } };
        var members: std.ArrayList(ast.Member) = .empty;
        var names: std.ArrayList(u8) = .empty;
        for (decl.constants, 0..) |constant, ordinal| {
            const name_literal = try arena.create(ast.Expr);
            name_literal.* = .{ .span = constant.name.span, .kind = .{ .literal = .{ .kind = .string, .text = try std.fmt.allocPrint(arena, "\"{s}\"", .{constant.name.text}) } } };
            const ordinal_literal = try arena.create(ast.Expr);
            ordinal_literal.* = .{ .span = constant.name.span, .kind = .{ .literal = .{ .kind = .integer, .text = try std.fmt.allocPrint(arena, "{d}", .{ordinal}) } } };
            var arguments: std.ArrayList(*const ast.Expr) = .empty;
            try arguments.appendSlice(arena, &.{ name_literal, ordinal_literal });
            if (constant.arguments) |extra| try arguments.appendSlice(arena, extra);
            const creation = try arena.create(ast.Expr);
            creation.* = .{ .span = constant.span, .kind = .{ .new = .{ .outer = null, .type = enum_type, .arguments = arguments.items, .body = constant.body } } };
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
        const plain_texts = try arena.alloc([]const u8, decl.components.len);
        const type_texts = try arena.alloc([]const u8, decl.components.len);
        for (decl.components, plain_texts, type_texts) |component, *plain, *text| {
            var out: std.Io.Writer.Allocating = .init(arena);
            sexpr.writeType(&out.writer, component.type) catch return error.OutOfMemory;
            plain.* = out.written();
            const nullable = annotationNamed(component.modifiers.annotations, "Nullable");
            text.* = if (nullable) try std.fmt.allocPrint(arena, "@Nullable {s}", .{plain.*}) else plain.*;
        }
        const own_type = try wildcardTypeText(arena, name, decl.type_params.len);
        var text: std.ArrayList(u8) = .empty;
        for (decl.components, type_texts) |component, type_text| {
            try text.print(arena, "private final {s} {s};\n", .{ type_text, component.name.text });
        }
        if (!c.hasCanonicalConstructor(decl, plain_texts)) {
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
            try text.print(arena, "public boolean equals(Object o) {{ if (this == o) return true; if (!(o instanceof {0s})) return false; {0s} other = ({0s}) o; return true", .{own_type});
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
                        .float => try std.fmt.allocPrint(arena, "Float.hashCode(this.{s})", .{field}),
                        .double => try std.fmt.allocPrint(arena, "Double.hashCode(this.{s})", .{field}),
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

    pub fn resolveSupertypes(c: *Checker, id: ClassId) Allocator.Error!void {
        if (c.classes.items[id].supertypes != .unresolved) return;
        c.classes.items[id].supertypes = .resolving;
        defer c.classes.items[id].supertypes = .resolved;
        const decl = c.classes.items[id].decl orelse return;
        const path = c.pathOf(id);
        const kind = c.classes.items[id].kind;
        try c.resolveBounds(id, &.{}, decl.type_params, c.classes.items[id].type_params[c.classes.items[id].outer_param_count..]);
        switch (c.classes.items[id].special) {
            .none => {},
            .enumeration => {
                const super = try c.findClassByQualifiedName("java.lang.Enum");
                c.classes.items[id].superclass = super;
                c.classes.items[id].super_type = .{ .class = .{ .id = super.?, .args = try c.arena.dupe(Type, &.{Type.of(id)}) } };
            },
            .record => {
                const super = try c.findClassByQualifiedName("java.lang.Record");
                c.classes.items[id].superclass = super;
            },
        }
        if (kind == .class and decl.kind == .class and decl.extends.len > 0) {
            if (c.resolveClassType(id, decl.extends[0])) |super| {
                const super_id = super.class.id;
                if (c.classes.items[super_id].kind == .interface) {
                    try c.note(path, decl.extends[0].span, "a class cannot extend interface {s}", .{c.classes.items[super_id].name});
                } else if (c.isSubclass(super_id, id)) {
                    try c.note(path, decl.name.span, "cyclic inheritance involving {s}", .{decl.name.text});
                } else {
                    c.classes.items[id].superclass = super_id;
                    c.classes.items[id].super_type = super;
                }
            } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.CheckError => {},
            }
        }
        const interface_types = if (kind == .interface) decl.extends else decl.implements;
        for (interface_types) |syntax| {
            const iface_type = c.resolveClassType(id, syntax) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.CheckError => continue,
            };
            const iface = iface_type.class.id;
            if (c.classes.items[iface].kind != .interface) {
                try c.note(path, syntax.span, "{s} is not an interface", .{c.classes.items[iface].name});
                continue;
            }
            try c.classes.items[id].interfaces.append(c.arena, iface);
            try c.classes.items[id].interface_types.append(c.arena, iface_type);
        }
    }

    fn resolveClassType(c: *Checker, context: ClassId, syntax: ast.Type) Error!Type {
        const resolved = try c.resolveType(context, syntax);
        if (resolved != .class) {
            try c.note(c.pathOf(context), syntax.span, "expected a class type", .{});
            return error.CheckError;
        }
        return resolved;
    }

    fn forgetProblems(c: *Checker, class: ClassId, member: ast.Member, noted: usize) void {
        if (c.diagnostics.items.len == noted) return;
        const name = switch (member) {
            .method => |method| method.name.text,
            .field => |field| field.declarators[0].name.text,
            else => "<init>",
        };
        c.unavailable.append(c.arena, .{ .class = class, .name = name, .reason = c.diagnostics.items[noted].message }) catch {};
        c.diagnostics.shrinkRetainingCapacity(noted);
    }

    pub fn whyMissing(c: *const Checker, class: ClassId, name: []const u8) Allocator.Error![]const u8 {
        for (c.unavailable.items) |member| {
            if (member.class != c.originOf(class) or !std.mem.eql(u8, member.name, name)) continue;
            return std.fmt.allocPrint(c.arena, " ({s}.{s} exists, but {s})", .{ c.classes.items[class].name, if (std.mem.eql(u8, name, "<init>")) "new" else name, member.reason });
        }
        return "";
    }

    pub fn declareMembers(c: *Checker, id: ClassId) Allocator.Error!void {
        const builder = c.classes.items[id];
        const path = builder.source_path orelse return;
        var has_constructor = false;
        for (builder.members, 0..) |*member, member_index| {
            const noted = c.diagnostics.items.len;
            defer if (builder.dependency) c.forgetProblems(id, member.*, noted);
            switch (member.*) {
                .field => |field| {
                    const static = field.modifiers.flags.static or builder.implicit or builder.kind == .interface;
                    if (static and builder.origin != null) continue;
                    const final = field.modifiers.flags.final or builder.kind == .interface;
                    const base = c.resolveDeclared(id, &.{}, field.modifiers, field.type) catch |err| switch (err) {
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
                            .nullness = declaredNullness(field.modifiers, field.type, try c.arrayOf(base, declarator.dims), builder.null_marked),
                            .access = memberAccess(field.modifiers.flags, builder.kind == .interface),
                        }, declarator.init, member_index, final);
                    }
                },
                .method => |*method| try c.declareMethod(id, path, method, builder),
                .constructor => |*constructor| {
                    has_constructor = true;
                    try c.declareConstructor(id, path, constructor);
                },
                .initializer, .type => {},
            }
        }
        if (builder.closure) |closure| if (closure.outer != null and closure.outer_field == null) {
            closure.outer_field = @intCast(c.fields.items.len);
            try c.addField(id, .{ .name = "this$0", .owner = id, .type = try c.thisType(closure.outer.?), .static = false, .span = .{ .start = 0, .end = 0 } }, null, null, true);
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
                .access = if (builder.special == .enumeration) .private else builder.access,
            }, .default_constructor);
        }
    }

    fn paramNullness(c: *Checker, syntax: []const ast.Param, resolved: []const Type, marked: bool) Allocator.Error![]const tir.Nullness {
        const result = try c.arena.alloc(tir.Nullness, resolved.len);
        for (syntax, resolved, result) |param, t, *slot| slot.* = declaredNullness(param.modifiers, param.type, t, marked);
        return result;
    }

    fn resolveParams(c: *Checker, id: ClassId, method_vars: []const *const TypeVar, params: []const ast.Param) Error![]const Type {
        const resolved = try c.arena.alloc(Type, params.len);
        for (params, resolved, 1..) |param, *param_type, position| {
            if (param.modifiers.flags.@"comptime" and !c.classes.items[id].superset) {
                try c.note(c.pathOf(id), param.name.span, "comptime needs a .javai file", .{});
                return error.CheckError;
            }
            if (param.variadic and position != params.len) {
                try c.note(c.pathOf(id), param.name.span, "a varargs parameter must be the last parameter", .{});
                return error.CheckError;
            }
            const declared = try c.resolveDeclared(id, method_vars, param.modifiers, param.type);
            param_type.* = if (param.variadic) try c.arrayOf(declared, 1) else declared;
        }
        return resolved;
    }

    fn declareMethod(c: *Checker, owner: ClassId, path: []const u8, method: *const ast.Method, builder: ClassBuilder) Allocator.Error!void {
        const flags = method.modifiers.flags;
        const marked = nullMarking(method.modifiers.annotations) orelse builder.null_marked;
        const static = flags.static or builder.implicit;
        if (static and builder.origin != null) return;
        const type_params = try c.declareTypeParams(method.type_params);
        try c.resolveBounds(owner, type_params, method.type_params, type_params);
        const abstract = flags.abstract or (builder.kind == .interface and !static and !flags.default and method.body == null);
        if (flags.native and (!builder.library or builder.dependency)) return c.note(path, method.name.span, "native methods aren't supported", .{});
        if (method.body == null and !abstract and !flags.native) {
            return c.note(path, method.name.span, "missing method body, or declare abstract", .{});
        }
        if (abstract and builder.kind == .class and !builder.abstract) {
            try c.note(path, method.name.span, "{s} is not abstract and declares abstract method {s}", .{ builder.name, method.name.text });
        }
        const params = c.resolveParams(owner, type_params, method.params) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CheckError => return,
        };
        const return_type = c.resolveDeclared(owner, type_params, method.modifiers, method.return_type) catch |err| switch (err) {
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
            .type_params = type_params,
            .return_nullness = declaredNullness(method.modifiers, method.return_type, return_type, marked),
            .param_nullness = try c.paramNullness(method.params, params, marked),
            .variadic = isVariadic(method.params),
            .generated = flags.generated,
            .access = memberAccess(flags, builder.kind == .interface),
        }, .{ .method = method });
    }

    fn declareConstructor(c: *Checker, owner: ClassId, path: []const u8, constructor: *const ast.Constructor) Allocator.Error!void {
        if (c.classes.items[owner].kind == .interface) return c.note(path, constructor.span, "interfaces cannot have constructors", .{});
        const declared = c.resolveParams(owner, &.{}, c.constructorParams(owner, constructor)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CheckError => return,
        };
        for (c.constructorParams(owner, constructor)) |param| if (param.modifiers.flags.@"comptime") {
            return c.note(path, param.name.span, "constructors can't have comptime parameters; use a static method", .{});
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
            .param_nullness = try std.mem.concat(c.arena, tir.Nullness, &.{
                if (params.len > declared.len) &.{ .unspecified, .unspecified } else &.{},
                try c.paramNullness(c.constructorParams(owner, constructor), declared, c.classes.items[owner].null_marked),
            }),
            .variadic = isVariadic(c.constructorParams(owner, constructor)),
            .generated = constructor.modifiers.flags.generated,
            .access = if (c.classes.items[owner].special == .enumeration) .private else memberAccess(constructor.modifiers.flags, false),
        }, .{ .constructor = constructor });
    }

    pub fn arrayOf(c: *Checker, base: Type, dims: u32) Allocator.Error!Type {
        var result = base;
        for (0..dims) |_| {
            const element = try c.arena.create(Type);
            element.* = result;
            result = .{ .array = element };
        }
        return result;
    }

    fn resolveType(c: *Checker, context: ClassId, syntax: ast.Type) Error!Type {
        return c.resolveTypeWith(context, &.{}, syntax, .reject);
    }

    pub fn resolveTypeIn(c: *Checker, context: ClassId, method_vars: []const *const TypeVar, syntax: ast.Type) Error!Type {
        return c.resolveTypeWith(context, method_vars, syntax, .reject);
    }

    const RawPolicy = enum { reject, wildcards, bare };

    pub fn resolveTypeWith(c: *Checker, context: ClassId, method_vars: []const *const TypeVar, syntax: ast.Type, raw: RawPolicy) Error!Type {
        const path = c.pathOf(context);
        switch (syntax.kind) {
            .primitive => |primitive| return switch (primitive) {
                inline else => |tag| @unionInit(Type, @tagName(tag), {}),
            },
            .array => |element| return c.arrayOf(try c.resolveTypeIn(context, method_vars, element.*), 1),
            .annotated => |annotated| return c.boxedWhenNullable(annotated.annotations, annotated.type.*, try c.resolveTypeWith(context, method_vars, annotated.type.*, raw)),
            .capture => return object_type,
            .wildcard => {
                try c.note(path, syntax.span, "wildcards are only allowed as type arguments", .{});
                return error.CheckError;
            },
            .named => |segments| {
                const last = segments[segments.len - 1];
                if (segments.len == 1 and last.arguments == null) {
                    if (c.findTypeVar(context, method_vars, last.name.text)) |variable| return variable.fixed orelse .{ .type_var = variable };
                }
                const id = try c.findClassBySegments(context, segments) orelse {
                    try c.note(path, syntax.span, "cannot find class {s}", .{try segmentsText(c.arena, segments)});
                    return error.CheckError;
                };
                if (segments.len == 1) try c.rejectImportClash(path, syntax.span, context, segments[0].name.text);
                if (!c.canAccessClass(context, id)) {
                    try c.note(path, syntax.span, "{s}", .{try c.classAccessProblem(context, id)});
                    return error.CheckError;
                }
                const vars = c.classes.items[id].type_params;
                const inherited = c.classes.items[id].outer_param_count;
                const own = vars.len - inherited;
                const outer_syntax: ?[]const ast.Type = if (segments.len >= 2) segments[segments.len - 2].arguments else null;
                for (segments[0 .. segments.len - 1], 0..) |segment, index| {
                    if (segment.arguments == null or (inherited > 0 and index == segments.len - 2)) continue;
                    try c.note(path, syntax.span, "type arguments on an outer class aren't supported here", .{});
                    return error.CheckError;
                }
                const outer_args: []const Type = if (inherited == 0) &.{} else if (outer_syntax) |given| blk: {
                    if (given.len != inherited) {
                        try c.note(path, syntax.span, "wrong number of type arguments for the outer class of {s}; required {d}", .{ c.classes.items[id].name, inherited });
                        return error.CheckError;
                    }
                    const args = try c.arena.alloc(Type, given.len);
                    for (given, args) |argument, *slot| slot.* = try c.resolveTypeArgument(context, method_vars, argument);
                    break :blk args;
                } else try c.outerArgs(context, id);
                const arguments = last.arguments orelse {
                    if (own == 0) return c.genericType(id, outer_args);
                    if (raw == .bare) return if (inherited == 0) Type.of(id) else .{ .class = .{ .id = id, .args = outer_args } };
                    if (raw == .wildcards) return c.genericType(id, try c.bindWildcards(context, id, try std.mem.concat(c.arena, Type, &.{ outer_args, try c.unboundedArgs(own) })));
                    try c.note(path, syntax.span, "raw type {s} isn't allowed; add type arguments", .{c.classes.items[id].name});
                    return error.CheckError;
                };
                if (arguments.len == 0 and raw == .bare) return Type.of(id);
                if (arguments.len == 0) {
                    try c.note(path, syntax.span, "cannot infer type arguments for {s} here", .{c.classes.items[id].name});
                    return error.CheckError;
                }
                if (arguments.len != own) {
                    try c.note(path, syntax.span, "wrong number of type arguments for {s}; required {d}", .{ c.classes.items[id].name, own });
                    return error.CheckError;
                }
                const args = try c.arena.alloc(Type, arguments.len);
                for (arguments, args) |argument, *slot| slot.* = try c.resolveTypeArgument(context, method_vars, argument);
                return c.genericType(id, try c.bindWildcards(context, id, try std.mem.concat(c.arena, Type, &.{ outer_args, args })));
            },
        }
    }

    pub fn resolveTypeArgument(c: *Checker, context: ClassId, method_vars: []const *const TypeVar, syntax: ast.Type) Error!Type {
        switch (syntax.kind) {
            .wildcard => |bound| {
                const bound_type: Type = if (bound) |given| try c.resolveTypeIn(context, method_vars, given.type.*) else object_type;
                if (bound_type.isPrimitive()) return bound_type;
                const wildcard = try c.arena.create(types.Wildcard);
                wildcard.* = if (bound) |given| .{
                    .kind = if (given.kind == .extends) .extends else .super,
                    .bound = bound_type,
                } else .{ .kind = .unbounded, .bound = object_type };
                return .{ .wildcard = wildcard };
            },
            .primitive => {
                if (c.classes.items[context].superset) return c.resolveTypeIn(context, method_vars, syntax);
                try c.note(c.pathOf(context), syntax.span, "primitive type arguments need a .javai file (or use a box like Integer)", .{});
                return error.CheckError;
            },
            .capture => return (try c.unboundedArgs(1))[0],
            .annotated => |annotated| return c.boxedWhenNullable(annotated.annotations, annotated.type.*, try c.resolveTypeArgument(context, method_vars, annotated.type.*)),
            else => return c.resolveTypeIn(context, method_vars, syntax),
        }
    }

    fn unboundedArgs(c: *Checker, count: usize) Allocator.Error![]const Type {
        const wildcard = try c.arena.create(types.Wildcard);
        wildcard.* = .{ .kind = .unbounded, .bound = object_type };
        const args = try c.arena.alloc(Type, count);
        @memset(args, .{ .wildcard = wildcard });
        return args;
    }

    pub fn findTypeVar(c: *const Checker, context: ClassId, method_vars: []const *const TypeVar, name: []const u8) ?*const TypeVar {
        if (variableNamed(method_vars, name) orelse c.classVariableNamed(context, name)) |found| return found;
        var scope = c.type_scope;
        while (scope) |checker| : (scope = checker.parent) {
            if (variableNamed(checker.type_names, name) orelse c.classVariableNamed(checker.class, name)) |found| return found;
        }
        return null;
    }

    fn classVariableNamed(c: *const Checker, id: ClassId, name: []const u8) ?*const TypeVar {
        const class = c.classes.items[id];
        return variableNamed(class.type_params, name) orelse variableNamed(class.fixed_vars, name);
    }

    fn findClassBySegments(c: *Checker, context: ClassId, segments: []const ast.Type.Segment) Allocator.Error!?ClassId {
        if (try c.findClass(context, segments[0].name.text)) |first| {
            var current = first;
            for (segments[1..]) |segment| current = try c.findMemberType(current, segment.name.text) orelse return null;
            return current;
        }
        var split = segments.len - 1;
        while (split > 0) : (split -= 1) {
            const qualified = try segmentsText(c.arena, segments[0 .. split + 1]);
            if (try c.findClassByQualifiedName(qualified)) |found| {
                var current = found;
                for (segments[split + 1 ..]) |segment| current = try c.findMemberType(current, segment.name.text) orelse return null;
                return current;
            }
        }
        return null;
    }

    pub fn findNested(c: *Checker, outer_id: ClassId, name: []const u8) Allocator.Error!?ClassId {
        const outer = c.originOf(outer_id);
        for (try c.classesNamed(name)) |id| {
            const class = c.classes.items[id];
            if (class.origin == null and class.enclosing == outer) return id;
        }
        return null;
    }

    fn classesNamed(c: *Checker, name: []const u8) Allocator.Error![]const ClassId {
        while (c.named_through < c.classes.items.len) : (c.named_through += 1) try c.indexClass(@intCast(c.named_through));
        return if (c.classes_by_name.get(name)) |ids| ids.items else &.{};
    }

    fn indexClass(c: *Checker, id: ClassId) Allocator.Error!void {
        const entry = try c.classes_by_name.getOrPut(c.arena, c.classes.items[id].name);
        if (!entry.found_existing) entry.value_ptr.* = .empty;
        try entry.value_ptr.append(c.arena, id);
    }

    fn importedNames(c: *Checker, imports: []const ast.Import, kind: ast.Import.Kind) Allocator.Error![]const ImportedName {
        var names: std.ArrayList(ImportedName) = .empty;
        for (imports) |import| {
            if (import.kind != kind) continue;
            const parts = import.name.parts;
            if (import.on_demand) {
                try names.append(c.arena, .{ .package = try joinNames(c.arena, parts), .name = null });
            } else if (parts.len > 1) {
                try names.append(c.arena, .{ .package = try joinNames(c.arena, parts[0 .. parts.len - 1]), .name = parts[parts.len - 1].text });
            }
        }
        return names.items;
    }

    pub fn findClass(c: *Checker, context: ?ClassId, name: []const u8) Allocator.Error!?ClassId {
        var current = context;
        while (current) |id| : (current = c.classes.items[id].enclosing) {
            if (try c.findMemberType(id, name)) |found| return found;
        }
        const imports: []const ImportedName = if (context) |id| c.classes.items[id].imports else &.{};
        const static_imports: []const ImportedName = if (context) |id| c.classes.items[id].static_imports else &.{};
        for ([_][]const ImportedName{ imports, static_imports }) |list| for (list) |import| {
            const imported = import.name orelse continue;
            if (!std.mem.eql(u8, imported, name)) continue;
            if (try c.findImported(import.package, name)) |found| return found;
        };
        if (try c.findTopLevel(if (context) |id| c.classes.items[id].package else "", name)) |found| return found;
        for ([_][]const ImportedName{ imports, static_imports }) |list| for (list) |import| {
            if (import.name != null) continue;
            if (try c.findImported(import.package, name)) |found| return found;
        };
        return try c.findTopLevel("java.lang", name) orelse c.findUnlisted(if (context) |id| c.classes.items[id].package else "", name);
    }

    fn rejectImportClash(c: *Checker, path: []const u8, span: ast.Span, context: ClassId, name: []const u8) Error!void {
        const both = try c.importClash(context, name) orelse return;
        try c.note(path, span, "reference to {s} is ambiguous: both {s} and {s} match", .{ name, c.classes.items[both[0]].binary_name, c.classes.items[both[1]].binary_name });
        return error.CheckError;
    }

    fn importClash(c: *Checker, context: ClassId, name: []const u8) Allocator.Error!?[2]ClassId {
        const class = c.classes.items[context];
        for (class.imports) |import| if (import.name == null) break else {} else return null;
        var current: ?ClassId = context;
        while (current) |id| : (current = c.classes.items[id].enclosing) {
            if (try c.findMemberType(id, name) != null) return null;
        }
        for (class.imports) |import| if (import.name) |imported| if (std.mem.eql(u8, imported, name)) return null;
        if (try c.findTopLevel(class.package, name) != null) return null;
        var first: ?ClassId = null;
        for (class.imports) |import| {
            if (import.name != null) continue;
            const found = try c.findImported(import.package, name) orelse continue;
            if (first) |seen| {
                if (seen != found) return .{ seen, found };
            } else first = found;
        }
        const seen = first orelse return null;
        const lang = try c.findTopLevel("java.lang", name) orelse return null;
        return if (lang != seen) .{ seen, lang } else null;
    }

    fn findUnlisted(c: *Checker, package: []const u8, name: []const u8) Allocator.Error!?ClassId {
        const roots = c.roots orelse return null;
        if (!std.ascii.isUpper(name[0])) return null;
        for ((try roots.package(package)).files) |*file| {
            if (file.loaded) continue;
            const text = try roots.text(file) orelse continue;
            if (std.mem.indexOf(u8, text, name) == null or !declaresType((try parser.parse(c.arena, text)).unit, name)) continue;
            try c.loadFile(package, file);
            return try c.declaredTopLevel(package, name);
        }
        return null;
    }

    fn findImported(c: *Checker, container: []const u8, name: []const u8) Allocator.Error!?ClassId {
        if (try c.findTopLevel(container, name)) |found| return found;
        const outer = try c.findDotted(container) orelse return null;
        return try c.findNested(outer, name);
    }

    fn findDotted(c: *Checker, dotted: []const u8) Allocator.Error!?ClassId {
        if (try c.findClassByQualifiedName(dotted)) |id| return id;
        const split = std.mem.lastIndexOfScalar(u8, dotted, '.') orelse return null;
        const outer = try c.findDotted(dotted[0..split]) orelse return null;
        return try c.findNested(outer, dotted[split + 1 ..]);
    }

    pub fn staticImportOwners(c: *Checker, context: ClassId, name: []const u8) Allocator.Error![]const ClassId {
        var owners: std.ArrayList(ClassId) = .empty;
        for ([_]bool{ true, false }) |single| {
            for (c.classes.items[context].static_imports) |import| {
                if (single != (import.name != null)) continue;
                if (import.name) |imported| if (!std.mem.eql(u8, imported, name)) continue;
                if (try c.findDotted(import.package)) |owner| try appendUniqueId(c.arena, &owners, owner);
            }
            if (owners.items.len > 0) return owners.items;
        }
        return owners.items;
    }

    pub fn findMemberType(c: *Checker, id: ClassId, name: []const u8) Allocator.Error!?ClassId {
        if (try c.findNested(id, name)) |nested| return nested;
        if (c.classes.items[id].supertypes == .unresolved and c.classes.items[id].origin == null) try c.resolveSupertypes(id);
        const class = c.classes.items[id];
        if (class.superclass) |super_id| if (try c.findMemberType(super_id, name)) |found| return found;
        for (class.interfaces.items) |interface_id| if (try c.findMemberType(interface_id, name)) |found| return found;
        return null;
    }

    fn declaredTopLevel(c: *Checker, package: []const u8, name: []const u8) Allocator.Error!?ClassId {
        for (try c.classesNamed(name)) |id| {
            const class = c.classes.items[id];
            if (class.enclosing == null and (!class.library or class.dependency) and std.mem.eql(u8, class.package, package)) return id;
        }
        return null;
    }

    fn findTopLevel(c: *Checker, package: []const u8, name: []const u8) Allocator.Error!?ClassId {
        if (try c.declaredTopLevel(package, name)) |id| return id;
        if (try c.loadFromRoots(package, name)) if (try c.declaredTopLevel(package, name)) |id| return id;
        var buffer: [256]u8 = undefined;
        const qualified = std.fmt.bufPrint(&buffer, "{s}.{s}", .{ package, name }) catch return null;
        const position = library.find(qualified) orelse return null;
        return try c.loadLibrary(position);
    }

    pub fn findClassByQualifiedName(c: *Checker, qualified: []const u8) Allocator.Error!?ClassId {
        const split = std.mem.lastIndexOfScalar(u8, qualified, '.') orelse return null;
        return c.findTopLevel(qualified[0..split], qualified[split + 1 ..]);
    }

    pub fn isSubclass(c: *const Checker, from: ClassId, to: ClassId) bool {
        var current: ?ClassId = from;
        while (current) |id| : (current = c.classes.items[id].superclass) {
            if (id == to) return true;
        }
        return false;
    }

    pub fn implementsInterface(c: *const Checker, from: ClassId, iface: ClassId) bool {
        var current: ?ClassId = from;
        while (current) |id| : (current = c.classes.items[id].superclass) {
            if (id == iface) return true;
            for (c.classes.items[id].interfaces.items) |direct| {
                if (c.implementsInterface(direct, iface)) return true;
            }
        }
        return false;
    }

    pub fn isSubtype(c: *Checker, from: Type, to: Type) Allocator.Error!bool {
        if (from.eql(to)) return true;
        switch (from) {
            .null => return to.isReference(),
            .class, .type_var => {},
            .array => |element| return switch (to) {
                .class => |target| target.id == types.object_id,
                .array => |target_element| element.isReference() and target_element.isReference() and try c.isSubtype(element.*, target_element.*),
                else => false,
            },
            .wildcard => return try c.isSubtype(generics.upperBound(from), to),
            else => return false,
        }
        if (to != .class) return false;
        const view = try c.asSuper(from, to.class.id) orelse return false;
        if (to.class.args.len == 0) return true;
        if (view.args.len != to.class.args.len) return false;
        for (view.args, to.class.args) |actual, wanted| if (!try c.contains(actual, wanted)) return false;
        return true;
    }

    pub fn contains(c: *Checker, actual: Type, wanted: Type) Allocator.Error!bool {
        if (wanted != .wildcard) return actual.eql(wanted);
        const bound = wanted.wildcard.bound;
        return switch (wanted.wildcard.kind) {
            .unbounded => true,
            .extends => try c.isSubtype(generics.upperBound(actual), bound),
            .super => if (actual == .wildcard)
                actual.wildcard.kind == .super and try c.isSubtype(bound, actual.wildcard.bound)
            else
                try c.isSubtype(bound, actual),
        };
    }

    fn isInterface(c: *const Checker, t: Type) bool {
        return t == .class and c.classes.items[t.class.id].kind == .interface;
    }

    pub fn erasureWithWildcards(c: *Checker, t: Type) Allocator.Error!Type {
        return switch (t) {
            .class => |class| if (class.args.len == 0) t else .{ .class = .{ .id = class.id, .args = try c.unboundedArgs(class.args.len) } },
            .array => |element| c.arrayOf(try c.erasureWithWildcards(element.*), 1),
            else => t,
        };
    }

    pub fn erasure(c: *Checker, t: Type) Allocator.Error!Type {
        return switch (t) {
            .class => |class| Type.of(class.id),
            .type_var => |variable| if (variable.bounds.len > 0) c.erasure(variable.bounds[0]) else object_type,
            .wildcard => c.erasure(generics.upperBound(t)),
            .array => |element| c.arrayOf(try c.erasure(element.*), 1),
            else => t,
        };
    }

    pub fn castable(c: *Checker, from: Type, to: Type) Allocator.Error!bool {
        if (try c.isSubtype(from, to) or try c.isSubtype(to, from)) return true;
        const from_erased = try c.erasure(from);
        const to_erased = try c.erasure(to);
        if (from_erased == .class and to_erased == .class) {
            const a = from_erased.class.id;
            const b = to_erased.class.id;
            return c.classes.items[a].kind == .interface or c.classes.items[b].kind == .interface or
                c.implementsInterface(a, b) or c.implementsInterface(b, a);
        }
        if (from_erased == .array and to_erased == .array) {
            return from_erased.array.isReference() and to_erased.array.isReference() and try c.castable(from_erased.array.*, to_erased.array.*);
        }
        return false;
    }

    pub fn checkedAtRuntime(c: *Checker, from: Type, to: Type) Allocator.Error!bool {
        return switch (to) {
            .type_var => false,
            .array => |element| element.* != .type_var and (from != .array or try c.checkedAtRuntime(from.array.*, element.*)),
            .class => |target| {
                for (target.args) |arg| {
                    if (arg != .wildcard or arg.wildcard.kind != .unbounded) break;
                } else return true;
                const from_id = (try c.erasure(from)).classId() orelse return false;
                const generic_view = try c.asSuper(try c.thisType(target.id), from_id) orelse return false;
                for (c.classes.items[target.id].type_params) |variable| {
                    if (!generics.mentions(.{ .class = generic_view }, &.{variable})) return false;
                }
                const view = try c.asSuper(to, from_id) orelse return false;
                return (Type{ .class = view }).eql(from);
            },
            else => true,
        };
    }

    pub fn commonSupertype(c: *Checker, a: Type, b: Type) Allocator.Error!Type {
        if (try c.isSubtype(a, b)) return b;
        if (try c.isSubtype(b, a)) return a;
        if (a == .class and b == .class) {
            var current: ?ClassId = c.classes.items[a.class.id].superclass;
            while (current) |id| : (current = c.classes.items[id].superclass) {
                const view: Type = .{ .class = (try c.asSuper(a, id)).? };
                if (!try c.isSubtype(b, view)) continue;
                const universal = id == types.object_id or std.mem.eql(u8, c.classes.items[id].binary_name, "java.lang.Record");
                return if (universal) (try c.sharedInterface(a, b)) orelse view else view;
            }
            return (try c.sharedInterface(a, b)) orelse object_type;
        }
        return object_type;
    }

    fn sharedInterface(c: *Checker, a: Type, b: Type) Allocator.Error!?Type {
        for (try c.ancestorsOf(a.class.id)) |id| {
            if (c.classes.items[id].kind != .interface) continue;
            const view: Type = .{ .class = try c.asSuper(a, id) orelse continue };
            if (try c.isSubtype(b, view)) return view;
        }
        return null;
    }

    pub fn permittedSubclasses(c: *Checker, id: ClassId) Allocator.Error![]const ClassId {
        const origin = c.originOf(id);
        const decl = (try c.declOf(origin)).?;
        var permitted: std.ArrayList(ClassId) = .empty;
        for (decl.permits) |syntax| {
            const resolved = c.resolveTypeWith(origin, &.{}, syntax, .bare) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.CheckError => continue,
            };
            if (resolved == .class) try appendUniqueId(c.arena, &permitted, c.originOf(resolved.class.id));
        }
        if (decl.permits.len > 0) return permitted.items;
        for (c.classes.items, 0..) |class, candidate| {
            if (class.origin == null and c.directlyExtends(class, origin)) try permitted.append(c.arena, @intCast(candidate));
        }
        return permitted.items;
    }

    fn directlyExtends(c: *const Checker, class: ClassBuilder, origin: ClassId) bool {
        if (class.superclass) |super| if (c.originOf(super) == origin) return true;
        for (class.interfaces.items) |iface| if (c.originOf(iface) == origin) return true;
        return false;
    }

    pub fn isSealed(c: *Checker, id: ClassId) Allocator.Error!bool {
        const decl = try c.declOf(id) orelse return false;
        return decl.modifiers.flags.sealed;
    }

    fn checkSealing(c: *Checker, id: ClassId) Allocator.Error!void {
        const class = c.classes.items[id];
        const decl = class.decl orelse return;
        if (class.library or class.origin != null) return;
        const supertypes = try std.mem.concat(c.arena, ClassId, &.{ if (class.superclass) |*super| super[0..1] else &.{}, class.interfaces.items });
        for (supertypes) |super| {
            if (!try c.isSealed(super)) continue;
            if (std.mem.indexOfScalar(ClassId, try c.permittedSubclasses(super), id) == null) {
                try c.note(class.source_path.?, decl.name.span, "class is not allowed to extend sealed class: {s} (as it is not listed in its 'permits' clause)", .{c.classes.items[c.originOf(super)].name});
            }
            const flags = decl.modifiers.flags;
            if (class.special == .none and !flags.final and !flags.sealed and !flags.non_sealed) {
                try c.note(class.source_path.?, decl.name.span, "sealed, non-sealed or final modifiers expected", .{});
            }
            return;
        }
    }

    pub fn inferFromSupertype(c: *Checker, id: ClassId, subject: Type) Allocator.Error!Type {
        const vars = c.classes.items[id].type_params;
        if (vars.len == 0) return Type.of(id);
        var inference = try Inference.init(c, vars);
        try inference.constrain(try c.thisType(id), generics.upperBound(subject), .result);
        const args = try c.arena.dupe(Type, try c.unboundedArgs(vars.len));
        for (inference.bounds, args) |bounds, *slot| if (bounds.equal) |equal| {
            slot.* = equal;
        };
        return c.genericType(id, args);
    }

    pub fn possibleSubtype(c: *Checker, candidate: Type, subject: types.ClassType) Allocator.Error!bool {
        const view = try c.asGeneric(candidate, c.originOf(subject.id)) orelse return false;
        for (try c.expandArgs(view), try c.expandArgs(subject)) |mine, theirs| {
            if (mine == .wildcard or theirs == .wildcard or MethodChecker.hasTypeVars(mine) or MethodChecker.hasTypeVars(theirs)) continue;
            if (!mine.eql(theirs)) return false;
        }
        return true;
    }

    pub fn coversAll(c: *Checker, columns: []const Type, rows: []const []const Cover) Allocator.Error!bool {
        if (rows.len == 0) return false;
        if (columns.len == 0) return true;
        const subject: Type = switch (columns[0]) {
            .type_var, .wildcard => try c.erasure(columns[0]),
            else => columns[0],
        };
        var total: std.ArrayList([]const Cover) = .empty;
        for (rows) |row| if (try c.coversType(row[0], subject)) try total.append(c.arena, row[1..]);
        if (try c.coversAll(columns[1..], total.items)) return true;
        if (subject != .class) return false;
        const class = c.classes.items[subject.class.id];
        if (class.special == .enumeration) return c.coversConstants(subject.class.id, columns[1..], rows);
        if (class.special == .record) return c.coversComponents(subject, columns[1..], rows);
        if (!class.abstract or !try c.isSealed(subject.class.id)) return false;
        for (try c.permittedSubclasses(subject.class.id)) |permitted| {
            const candidate = try c.inferFromSupertype(permitted, subject);
            if (!try c.possibleSubtype(candidate, subject.class)) continue;
            if (!try c.coversAll(try std.mem.concat(c.arena, Type, &.{ &.{candidate}, columns[1..] }), rows)) return false;
        }
        return true;
    }

    fn coversType(c: *Checker, cover: Cover, subject: Type) Allocator.Error!bool {
        return switch (cover) {
            .any => true,
            .type => |t| t.eql(subject) or (t == .class and try c.asGeneric(subject, c.originOf(t.class.id)) != null) or try c.isSubtype(subject, t),
            .record, .constant => false,
        };
    }

    fn coversConstants(c: *Checker, id: ClassId, rest: []const Type, rows: []const []const Cover) Allocator.Error!bool {
        const decl = (try c.declOf(id)).?;
        for (decl.constants) |constant| {
            const field = c.findField(id, constant.name.text) orelse return false;
            var matching: std.ArrayList([]const Cover) = .empty;
            for (rows) |row| {
                const matches = if (row[0] == .constant) row[0].constant == field else try c.coversType(row[0], Type.of(id));
                if (matches) try matching.append(c.arena, row[1..]);
            }
            if (!try c.coversAll(rest, matching.items)) return false;
        }
        return decl.constants.len > 0;
    }

    fn coversComponents(c: *Checker, subject: Type, rest: []const Type, rows: []const []const Cover) Allocator.Error!bool {
        const components = try c.componentTypes(subject);
        var expanded: std.ArrayList([]const Cover) = .empty;
        for (rows) |row| {
            const parts: []const Cover = if (row[0] == .record) blk: {
                if (row[0].record.class != c.originOf(subject.class.id)) continue;
                break :blk row[0].record.parts;
            } else if (try c.coversType(row[0], subject)) blk: {
                const wildcards = try c.arena.alloc(Cover, components.len);
                @memset(wildcards, .any);
                break :blk wildcards;
            } else continue;
            try expanded.append(c.arena, try std.mem.concat(c.arena, Cover, &.{ parts, row[1..] }));
        }
        return c.coversAll(try std.mem.concat(c.arena, Type, &.{ components, rest }), expanded.items);
    }

    pub fn componentTypes(c: *Checker, record: Type) Allocator.Error![]const Type {
        const components = (try c.declOf(record.class.id)).?.components;
        const result = try c.arena.alloc(Type, components.len);
        for (components, result) |component, *slot| {
            const accessor = c.methods.items[c.findMethod(record.class.id, component.name.text, &.{}).?];
            slot.* = generics.upperBound(try c.substitute(accessor.return_type, try c.memberSubstitution(record, accessor.owner)));
        }
        return result;
    }

    pub fn invocationConvertible(c: *Checker, from: Type, to: Type) Allocator.Error!bool {
        return from.eql(to) or Type.widensTo(from, to) or try c.isSubtype(from, to);
    }

    fn outermost(c: *const Checker, id: ClassId) ClassId {
        var current = id;
        while (c.classes.items[current].enclosing) |outer| current = outer;
        return c.originOf(current);
    }

    pub fn canAccess(c: *const Checker, from: ClassId, owner: ClassId, access: tir.Access) bool {
        if (access == .public or c.classes.items[from].library or c.classes.items[c.outermost(from)].trusted) return true;
        const same_package = std.mem.eql(u8, c.classes.items[from].package, c.classes.items[owner].package);
        return switch (access) {
            .public => true,
            .private => c.outermost(from) == c.outermost(owner),
            .package => same_package,
            .protected => same_package or blk: {
                var current: ?ClassId = from;
                while (current) |id| : (current = c.classes.items[id].enclosing) {
                    if (c.originOf(id) == c.originOf(owner) or c.isSubclass(id, owner)) break :blk true;
                }
                break :blk false;
            },
        };
    }

    pub fn canAccessClass(c: *const Checker, from: ClassId, id: ClassId) bool {
        var current: ?ClassId = id;
        while (current) |class_id| : (current = c.classes.items[class_id].enclosing) {
            if (!c.canAccess(from, class_id, c.classes.items[class_id].access)) return false;
        }
        return true;
    }

    pub fn classAccessProblem(c: *Checker, from: ClassId, id: ClassId) Allocator.Error![]const u8 {
        var current = id;
        while (c.canAccess(from, current, c.classes.items[current].access)) current = c.classes.items[current].enclosing.?;
        const class = c.classes.items[current];
        if (class.enclosing) |outer| return c.accessProblem(class.name, outer, class.access);
        return std.fmt.allocPrint(c.arena, "{s} is not public in {s}; cannot be accessed from outside package", .{ class.name, class.package });
    }

    pub fn accessProblem(c: *Checker, member: []const u8, owner: ClassId, access: tir.Access) Allocator.Error![]const u8 {
        const owner_name = c.classes.items[owner].name;
        return switch (access) {
            .private => std.fmt.allocPrint(c.arena, "{s} has private access in {s}", .{ member, owner_name }),
            .protected => std.fmt.allocPrint(c.arena, "{s} has protected access in {s}", .{ member, owner_name }),
            else => std.fmt.allocPrint(c.arena, "{s} is not public in {s}; cannot be accessed from outside package", .{ member, owner_name }),
        };
    }

    pub fn findField(c: *const Checker, class: ClassId, name: []const u8) ?tir.FieldId {
        var current: ?ClassId = class;
        while (current) |id| : (current = c.classes.items[id].superclass) {
            for (c.classes.items[id].fields.items) |field_id| {
                if (std.mem.eql(u8, c.fields.items[field_id].name, name)) return field_id;
            }
            if (c.classes.items[id].origin) |origin| for (c.classes.items[origin].fields.items) |field_id| {
                const field = c.fields.items[field_id];
                if (field.static and std.mem.eql(u8, field.name, name)) return field_id;
            };
            for (c.classes.items[id].interfaces.items) |iface| {
                if (c.findField(iface, name)) |field_id| return field_id;
            }
        }
        return null;
    }

    fn checkClass(c: *Checker, id: ClassId) Allocator.Error!void {
        return c.checkClassWithin(id, null);
    }

    pub fn checkClassWithin(c: *Checker, id: ClassId, parent: ?*MethodChecker) Allocator.Error!void {
        const path = c.classes.items[id].source_path orelse return;
        if (parent == null and (try c.checked_classes.getOrPut(c.arena, id)).found_existing) return;
        try c.checkSealing(id);
        const method_count = c.classes.items[id].methods.items.len;
        for (0..method_count) |index| try c.checkMethodWithin(c.classes.items[id].methods.items[index], parent);
        try c.checkStaticInit(id, path, parent);
    }

    pub fn checkMethod(c: *Checker, method_id: tir.MethodId) Allocator.Error!void {
        return c.checkMethodWithin(method_id, null);
    }

    pub fn checkStaticInitOnce(c: *Checker, id: ClassId) Allocator.Error!void {
        try c.checkStaticInit(id, c.classes.items[id].source_path orelse return, null);
    }

    pub fn isThrowableClass(c: *const Checker, id: ClassId) bool {
        const throwable = c.loaded[library.find("java.lang.Throwable").?] orelse return false;
        return c.isSubclass(id, throwable);
    }

    pub fn staticFieldCode(c: *Checker, mc: *MethodChecker, span: ast.Span, field_id: tir.FieldId) Error!?tir.Code {
        if (c.field_codes.get(field_id)) |code| return code;
        const field = c.fields.items[field_id];
        if (c.fields_in_progress.contains(field_id)) return mc.fail(span, "{s} needs its own value to work out its value", .{field.name});
        const init = try c.fieldInit(field_id) orelse {
            for (try c.membersOf(field.owner)) |member| if (member == .initializer and member.initializer.static) {
                return mc.fail(span, "{s} gets its value in a static block, and those don't run at comptime", .{field.name});
            };
            return null;
        };
        try c.fields_in_progress.put(c.arena, field_id, {});
        defer _ = c.fields_in_progress.remove(field_id);
        var fc = try MethodChecker.start(c, field.owner, c.pathOf(field.owner), .{
            .name = "<clinit>",
            .owner = field.owner,
            .kind = .static,
            .abstract = false,
            .private = true,
            .params = &.{},
            .return_type = .void,
            .body = .unchecked,
            .span = field.span,
        }, null);
        const saved_scope = c.type_scope;
        c.type_scope = &fc;
        defer c.type_scope = saved_scope;
        const assignment = try fc.checkFieldInit(field_id, init);
        const code = try fc.finish(try c.arena.dupe(tir.Stmt, &.{.{ .expr = assignment }}));
        try c.field_codes.put(c.arena, field_id, code);
        return code;
    }

    pub fn isComptimeField(c: *Checker, field_id: tir.FieldId) Allocator.Error!bool {
        const members = try c.membersOf(c.fields.items[field_id].owner);
        const index = c.field_members.items[field_id] orelse return false;
        const member = members[index];
        return member == .field and member.field.modifiers.flags.@"comptime";
    }

    pub fn checkMethodWithin(c: *Checker, method_id: tir.MethodId, parent: ?*MethodChecker) Allocator.Error!void {
        const method = c.methods.items[method_id];
        const id = method.owner;
        const path = c.classes.items[id].source_path orelse return;
        if (parent == null) {
            if (method.body == .code or try comptime_eval.dependsOnType(c, method_id)) return;
            if (comptime_eval.hasComptimeParams(c, method_id) and !comptime_eval.isVersion(c, method_id)) return;
        }
        const saved_recording = c.recording;
        defer c.recording = saved_recording;
        if (c.records_reaches and parent == null) c.recording = try c.recordingFor(&c.method_reaches, method_id);
        try c.checking.put(c.arena, method_id, {});
        defer _ = c.checking.remove(method_id);
        const saved_specialization = c.specialization;
        const saved_version = c.current_version;
        if (parent == null) {
            c.specialization = try c.describeFixed(method_id, id);
            c.current_version = if (c.call_sites.contains(method_id)) method_id else null;
        }
        defer {
            c.specialization = saved_specialization;
            c.current_version = saved_version;
        }
        const code: ?tir.Code = switch (try c.methodDecl(method_id)) {
            .none => null,
            .method => |decl| if (decl.body) |body| blk: {
                var mc = try MethodChecker.start(c, id, path, method, parent);
                if (c.method_fixed_vars.get(method_id)) |fixed| mc.type_names = try std.mem.concat(c.arena, *const TypeVar, &.{ method.type_params, fixed });
                const saved = c.type_scope;
                c.type_scope = &mc;
                defer c.type_scope = saved;
                try mc.declareParams(decl.params);
                try mc.declareTypeParams();
                try comptime_eval.bindParameters(&mc, method_id);
                break :blk try mc.finish(try mc.checkStatements(body.statements));
            } else null,
            .constructor => |decl| try c.checkConstructor(id, path, method, c.constructorParams(id, decl), decl.body.statements, decl.params == null, parent),
            .default_constructor => try c.checkConstructor(id, path, method, &.{}, &.{}, false, parent),
        };
        if (code) |checked| c.methods.items[method_id].body = .{ .code = checked };
    }

    fn reachRuntimeRoots(c: *Checker) Allocator.Error!void {
        const runtime = try c.findClassByQualifiedName("java.lang.JavaiRuntime") orelse return;
        for (c.classes.items[runtime].methods.items) |method_id| try c.reachMethod(method_id);
    }

    fn drainReachable(c: *Checker) Allocator.Error!void {
        while (true) {
            if (c.pending_specialized.pop()) |id| {
                try c.checkClass(id);
            } else if (c.pending_classes.pop()) |id| {
                try c.checkStaticInit(id, c.classes.items[id].source_path orelse continue, null);
            } else if (c.pending_methods.pop()) |method_id| {
                try c.checkMethod(method_id);
            } else if (c.pending_replays.pop()) |index| {
                for (try precompiled.reaches(c.arena, index)) |reach| switch (reach.kind) {
                    .method => try c.reachMethod(reach.id),
                    .overrides => try c.reachOverrides(reach.id),
                    .class => try c.reachClass(reach.id),
                };
            } else return;
        }
    }

    fn reachClass(c: *Checker, id: ClassId) Allocator.Error!void {
        var current: ?ClassId = id;
        while (current) |class_id| : (current = c.classes.items[class_id].superclass) {
            if (!c.classes.items[class_id].library) continue;
            if (class_id < c.prelowered_classes) {
                if (!(try c.reached_classes.getOrPut(c.arena, class_id)).found_existing and c.follows_library_calls) {
                    try c.pending_replays.append(c.arena, c.prelowered_methods + class_id);
                }
                continue;
            }
            if ((try c.reached_classes.getOrPut(c.arena, class_id)).found_existing) return;
            try c.pending_classes.append(c.arena, class_id);
        }
    }

    fn reachMethod(c: *Checker, method_id: tir.MethodId) Allocator.Error!void {
        const owner = c.methods.items[method_id].owner;
        try c.reachClass(owner);
        if (!c.classes.items[owner].library) return;
        if ((try c.reached_methods.getOrPut(c.arena, method_id)).found_existing) return;
        if (method_id >= c.prelowered_methods) {
            try c.pending_methods.append(c.arena, method_id);
        } else if (c.follows_library_calls) try c.pending_replays.append(c.arena, method_id);
    }

    fn reachOverrides(c: *Checker, method_id: tir.MethodId) Allocator.Error!void {
        if ((try c.overrides_reached.getOrPut(c.arena, method_id)).found_existing) return;
        try c.reachMethod(method_id);
        for (try c.libraryOverriders(method_id)) |candidate_id| try c.reachMethod(candidate_id);
        if (c.follows_library_calls and method_id < c.prelowered_methods) try c.pending_replays.append(c.arena, c.overridersIndex(method_id));
    }

    fn overridersIndex(c: *const Checker, method_id: tir.MethodId) u32 {
        return c.prelowered_methods + c.prelowered_classes + method_id;
    }

    pub fn libraryOverriders(c: *Checker, method_id: tir.MethodId) Allocator.Error![]const tir.MethodId {
        var found: std.ArrayList(tir.MethodId) = .empty;
        const method = c.methods.items[method_id];
        for (c.classes.items, 0..) |class, id| {
            if (!class.library or !c.implementsInterface(@intCast(id), method.owner)) continue;
            for (class.methods.items) |candidate_id| {
                const candidate = c.methods.items[candidate_id];
                if (candidate.kind != .instance or !std.mem.eql(u8, candidate.name, method.name)) continue;
                if (sameTypes(candidate.params, method.params) or std.mem.indexOfScalar(tir.MethodId, candidate.overrides, method_id) != null) {
                    try found.append(c.arena, candidate_id);
                }
            }
            for (class.implementations.items) |entry| {
                if (entry.interface_method == method_id) try found.append(c.arena, entry.method);
            }
        }
        return found.items;
    }

    fn recordingFor(c: *Checker, map: anytype, key: u32) Allocator.Error!*std.ArrayList(signatures.Reach) {
        const entry = try map.getOrPut(c.arena, key);
        if (!entry.found_existing) entry.value_ptr.* = .empty;
        return entry.value_ptr;
    }

    fn noteReach(c: *Checker, kind: signatures.Reach.Kind, id: u32) Allocator.Error!void {
        if (c.recording) |list| try list.append(c.arena, .{ .kind = kind, .id = id });
    }

    fn followLibraryCalls(c: *Checker) Allocator.Error!void {
        if (c.follows_library_calls or c.prelowered_methods == 0) return;
        c.follows_library_calls = true;
        var methods = c.reached_methods.keyIterator();
        while (methods.next()) |id| if (id.* < c.prelowered_methods) try c.pending_replays.append(c.arena, id.*);
        var classes = c.reached_classes.keyIterator();
        while (classes.next()) |id| if (id.* < c.prelowered_classes) try c.pending_replays.append(c.arena, c.prelowered_methods + id.*);
        var overridden = c.overrides_reached.keyIterator();
        while (overridden.next()) |id| if (id.* < c.prelowered_methods) try c.pending_replays.append(c.arena, c.overridersIndex(id.*));
    }

    pub fn reachMethodRecorded(c: *Checker, method_id: tir.MethodId) Allocator.Error!void {
        try c.noteReach(.method, method_id);
        try c.reachMethod(method_id);
    }

    pub fn reachExpr(c: *Checker, kind: tir.Expr.Kind) Allocator.Error!void {
        switch (kind) {
            .call => |call| switch (call.dispatch) {
                .static, .special => try c.reachMethodRecorded(call.method),
                .virtual, .interface => {
                    try c.noteReach(.overrides, call.method);
                    try c.reachOverrides(call.method);
                },
            },
            .new_object => |creation| try c.reachMethodRecorded(creation.constructor),
            .static_field => |field_id| {
                try c.noteReach(.class, c.fields.items[field_id].owner);
                try c.reachClass(c.fields.items[field_id].owner);
            },
            .baked => |baked| for (baked.nodes) |node| if (node == .static) {
                try c.noteReach(.class, c.fields.items[node.static].owner);
                try c.reachClass(c.fields.items[node.static].owner);
            },
            .concat => |parts| for (parts) |part| {
                const converts_by_call = switch (part.type) {
                    .class => |class_type| class_type.id != types.string_id,
                    .array, .type_var, .wildcard => true,
                    else => false,
                };
                if (converts_by_call) {
                    try c.noteReach(.overrides, c.methodNamed(types.object_id, "toString"));
                    return c.reachOverrides(c.methodNamed(types.object_id, "toString"));
                }
            },
            else => {},
        }
    }

    pub fn methodNamed(c: *const Checker, class: ClassId, name: []const u8) tir.MethodId {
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

    fn checkConstructor(c: *Checker, id: ClassId, path: []const u8, method: tir.Method, params: []const ast.Param, body: []const ast.Stmt, compact: bool, parent: ?*MethodChecker) Allocator.Error!tir.Code {
        var mc = try MethodChecker.start(c, id, path, method, parent);
        const saved = c.type_scope;
        c.type_scope = &mc;
        defer c.type_scope = saved;
        try mc.declareHiddenParams();
        if (c.classes.items[id].special == .enumeration) {
            _ = try mc.declareLocal("$name", string_type);
            _ = try mc.declareLocal("$ordinal", .int);
        }
        try mc.declareParams(params);
        var statements: std.ArrayList(tir.Stmt) = .empty;
        try mc.closureFieldAssignments(method.span, &statements);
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
        return try mc.finish(statements.items);
    }

    fn checkStaticInit(c: *Checker, id: ClassId, path: []const u8, parent: ?*MethodChecker) Allocator.Error!void {
        try c.ensureTrees(id);
        const saved_recording = c.recording;
        defer c.recording = saved_recording;
        if (c.records_reaches and parent == null) c.recording = try c.recordingFor(&c.class_reaches, id);
        const builder = c.classes.items[id];
        if (builder.origin != null or (try c.static_inits.getOrPut(c.arena, id)).found_existing) return;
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
        var mc = try MethodChecker.start(c, id, path, init_method, parent);
        const saved = c.type_scope;
        c.type_scope = &mc;
        defer c.type_scope = saved;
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
        method.body = .{ .code = try mc.finish(statements.items) };
        try c.addMethod(id, method, .none);
        c.classes.items[id].static_init = method_id;
    }

    fn findMain(c: *const Checker, path: []const u8) ?tir.MethodId {
        for (c.classes.items) |class| {
            if (class.library or !std.mem.eql(u8, class.source_path orelse continue, path)) continue;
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

fn declaresAbstract(decl: *const ast.TypeDecl) bool {
    for (decl.members) |member| if (member == .method and member.method.modifiers.flags.abstract) return true;
    return false;
}

fn declaresType(unit: ast.CompilationUnit, name: []const u8) bool {
    for (unit.members) |member| if (member == .type and std.mem.eql(u8, member.type.name.text, name)) return true;
    return false;
}

fn packageLabel(package: []const u8) []const u8 {
    return if (package.len == 0) "the unnamed package" else package;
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

fn wildcardTypeText(arena: Allocator, name: []const u8, param_count: usize) Allocator.Error![]const u8 {
    if (param_count == 0) return name;
    const arguments = try arena.alloc([]const u8, param_count);
    @memset(arguments, "?");
    return std.fmt.allocPrint(arena, "{s}<{s}>", .{ name, try std.mem.join(arena, ", ", arguments) });
}

pub fn referenceArgs(arena: Allocator, args: []const Type) Allocator.Error![]const Type {
    var references: std.ArrayList(Type) = .empty;
    for (args) |arg| if (!arg.isPrimitive()) try references.append(arena, arg);
    return references.items;
}

fn isVariadic(params: []const ast.Param) bool {
    return params.len > 0 and params[params.len - 1].variadic;
}

fn declaredNullness(modifiers: ast.Modifiers, syntax: ast.Type, resolved: Type, marked: bool) tir.Nullness {
    if (resolved.isPrimitive() or resolved == .void) return .non_null;
    const type_annotations: []const ast.Annotation = if (syntax.kind == .annotated) syntax.kind.annotated.annotations else &.{};
    for ([_][]const ast.Annotation{ modifiers.annotations, type_annotations }) |annotations| {
        if (annotationNamed(annotations, "Nullable")) return .nullable;
        if (annotationNamed(annotations, "NonNull")) return .non_null;
    }
    if (!marked or resolved == .type_var) return .unspecified;
    return .non_null;
}

fn memberAccess(flags: ast.Modifiers.Flags, in_interface: bool) tir.Access {
    if (flags.public or in_interface) return .public;
    if (flags.protected) return .protected;
    if (flags.private) return .private;
    return .package;
}

fn annotationNamed(annotations: []const ast.Annotation, name: []const u8) bool {
    for (annotations) |annotation| {
        const parts = annotation.name.parts;
        if (std.mem.eql(u8, parts[parts.len - 1].text, name)) return true;
    }
    return false;
}

fn samePattern(a: []const ?Type, b: []const ?Type) bool {
    if (a.len != b.len) return false;
    for (a, b) |left, right| {
        if ((left == null) != (right == null)) return false;
        if (left) |primitive| if (!primitive.eql(right.?)) return false;
    }
    return true;
}

pub fn primitivePattern(arena: Allocator, args: []const Type) Allocator.Error![]const ?Type {
    const pattern = try arena.alloc(?Type, args.len);
    for (args, pattern) |arg, *slot| slot.* = if (arg.isPrimitive()) arg else null;
    return pattern;
}

fn nullMarking(annotations: []const ast.Annotation) ?bool {
    if (annotationNamed(annotations, "NullMarked")) return true;
    if (annotationNamed(annotations, "NullUnmarked")) return false;
    return null;
}

fn memberIndex(members: []const ast.Member, decl: anytype) u32 {
    for (members, 0..) |*member, index| switch (member.*) {
        inline .method, .constructor => |*payload| if (comptime @TypeOf(payload) == @TypeOf(decl)) {
            if (payload == decl) return @intCast(index);
        },
        else => {},
    };
    unreachable;
}

fn listOf(comptime T: type, items: []const T) std.ArrayList(T) {
    return .fromOwnedSlice(@constCast(items));
}

fn diagnosticBefore(_: void, a: Diagnostic, b: Diagnostic) bool {
    const order = std.mem.order(u8, a.path, b.path);
    if (order != .eq) return order == .lt;
    return a.span.start < b.span.start;
}

const SignatureWalker = struct {
    arena: Allocator,
    unit_of_class: []const u32,
    position: u32,
    var_ids: *std.AutoHashMapUnmanaged(*const TypeVar, u32),
    needs: std.ArrayList(u32) = .empty,
    vars: std.ArrayList(*const TypeVar) = .empty,

    pub fn class(walker: *SignatureWalker, id: ClassId) Allocator.Error!void {
        const unit = walker.unit_of_class[id];
        if (unit != walker.position and std.mem.indexOfScalar(u32, walker.needs.items, unit) == null) try walker.needs.append(walker.arena, unit);
    }

    pub fn variable(walker: *SignatureWalker, given: *const TypeVar) Allocator.Error!bool {
        const entry = try walker.var_ids.getOrPut(walker.arena, given);
        if (entry.found_existing) return false;
        entry.value_ptr.* = @intCast(walker.var_ids.count() - 1);
        try walker.vars.append(walker.arena, given);
        return true;
    }
};

fn appendUniqueId(arena: Allocator, list: *std.ArrayList(ClassId), id: ClassId) Allocator.Error!void {
    if (std.mem.indexOfScalar(ClassId, list.items, id) == null) try list.append(arena, id);
}

pub fn runtimeRoots(c: *const Checker) []const tir.MethodId {
    const runtime = c.loaded[library.find("java.lang.JavaiRuntime").?].?;
    return c.classes.items[runtime].methods.items;
}

pub fn sameTypes(a: []const Type, b: []const Type) bool {
    if (a.len != b.len) return false;
    for (a, b) |left, right| if (!left.eql(right)) return false;
    return true;
}

fn checkWithLibrary(arena: Allocator, user_source: ?[]const u8, scope: Scope) !Result {
    var sources: std.ArrayList(Source) = .empty;
    if (user_source) |text| try sources.append(arena, .{ .path = "Main.javai", .unit = (try parser.parse(arena, text)).unit, .text = text });
    return check(arena, std.testing.io, sources.items, scope, null);
}

fn hasClass(program: tir.Program, binary_name: []const u8) bool {
    for (program.classes) |class| if (std.mem.eql(u8, class.binary_name, binary_name)) return true;
    return false;
}

fn findMethod(program: tir.Program, class_name: []const u8, method_name: []const u8, params: ?[]const Type) tir.Method {
    for (program.methods) |method| {
        const owner = program.classes[method.owner].binary_name;
        if (std.mem.eql(u8, owner, class_name) and std.mem.eql(u8, method.name, method_name) and (params == null or sameTypes(method.params, params.?))) return method;
    }
    std.debug.panic("no method {s}.{s}", .{ class_name, method_name });
}

test "prelowered library bodies aren't checked again, and unused classes aren't loaded" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const result = try checkWithLibrary(arena_state.allocator(), "class Main { public static void main(String[] args) { System.out.println(1); } }", .reachable_library);
    try std.testing.expectEqual(0, result.diagnostics.len);
    try std.testing.expect(findMethod(result.program, "java.io.PrintStream", "println", &.{.int}).body == .unchecked);
    try std.testing.expect(findMethod(result.program, "java.lang.Throwable", "toString", &.{}).body == .unchecked);
    try std.testing.expect(!hasClass(result.program, "java.lang.Math"));
    try std.testing.expect(!hasClass(result.program, "java.util.Comparator"));
}

test "the whole class library checks without errors" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const result = try checkWithLibrary(arena_state.allocator(), null, .whole_library);
    for (result.diagnostics) |diagnostic| std.debug.print("{s}: {s}\n", .{ diagnostic.path, diagnostic.message });
    try std.testing.expectEqual(0, result.diagnostics.len);
}

test "the collections check for every primitive type argument" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var fields: std.ArrayList(u8) = .empty;
    for (box_names, 0..) |names, index| {
        try fields.print(arena,
            \\ArrayList<{0s}> a{1d}; LinkedHashSet<{0s}> b{1d}; LinkedHashMap<{0s}, String> c{1d}; LinkedHashMap<String, {0s}> d{1d};
            \\LinkedHashMap<{0s}, {0s}> e{1d}; java.util.function.Function<{0s}, {0s}> f{1d}; Comparator<{0s}> g{1d};
            \\void m{1d}({0s} x) {{
            \\    List<{0s}> list = List.of(x, x); Set<{0s}> set = Set.of(x); Map<{0s}, {0s}> map = Map.of(x, x);
            \\    List<{0s}> all = Arrays.<{0s}>asList(x); Map<{0s}, {0s}> copy = Map.copyOf(map);
            \\    List<{0s}> many = Collections.nCopies(3, x); List<{0s}> fixed = Collections.unmodifiableList(all);
            \\}}
            \\
        , .{ names[0], index });
    }
    const source = try std.fmt.allocPrint(arena, "import java.util.*; class Main {{ {s} }}", .{fields.items});
    const result = try checkWithLibrary(arena, source, .whole_library);
    for (result.diagnostics) |diagnostic| std.debug.print("{s}:{d}: {s}\n", .{ diagnostic.path, diagnostic.span.start, diagnostic.message });
    try std.testing.expectEqual(0, result.diagnostics.len);
    try std.testing.expect(findMethod(result.program, "java.util.ArrayList<int>", "removeIf", null).body == .code);
}
