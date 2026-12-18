const std = @import("std");
const ast = @import("../syntax/ast.zig");
const bytecode = @import("../vm/bytecode.zig");
const checker_module = @import("checker.zig");
const lower = @import("../vm/lower.zig");
const tir = @import("tir.zig");
const types = @import("types.zig");
const vm_module = @import("../vm/vm.zig");
const walk = @import("walk.zig");

const Allocator = std.mem.Allocator;
const Checker = checker_module.Checker;
const Error = checker_module.Error;
const MethodChecker = checker_module.MethodChecker;
const Type = types.Type;
const Vm = vm_module.Vm;

const no_span: ast.Span = .{ .start = 0, .end = 0 };

pub fn evaluate(mc: *MethodChecker, value: *const tir.Expr) Error!*const tir.Expr {
    const c = mc.c;
    const arena = c.arena;
    const saved_probe = c.probe;
    c.probe = null;
    defer c.probe = saved_probe;
    const statements = try arena.dupe(tir.Stmt, &.{.{ .@"return" = value }});
    const root: tir.Method = .{
        .name = "comptime",
        .owner = mc.class,
        .kind = .static,
        .abstract = false,
        .private = true,
        .params = &.{},
        .return_type = value.type,
        .body = .{ .code = .{ .locals = mc.locals.items, .param_count = 0, .statements = statements, .target_count = mc.target_count } },
        .span = value.span,
    };
    const diagnostics = c.diagnostics.items.len;
    var reach: Reach = .{ .mc = mc, .span = value.span, .checks_locals = true };
    try walk.expression(&reach, value);
    reach.checks_locals = false;
    try reach.drain();
    if (c.diagnostics.items.len > diagnostics) return error.CheckError;
    const program = try snapshot(c, &reach, root);
    const main: tir.MethodId = @intCast(program.methods.len - 1);
    const lowered = try lower.lower(arena, program, main);
    var discarded: std.Io.Writer.Discarding = .init(&.{});
    var vm = try Vm.init(std.heap.smp_allocator, c.io, &lowered, &discarded.writer, &discarded.writer);
    defer vm.deinit();
    vm.at_comptime = true;
    try vm.prepare();
    const bits = vm.runFunction(main) catch |err| return explain(mc, value.span, &vm, err);
    return bake(mc, value, program, &vm, bits);
}

fn explain(mc: *MethodChecker, span: ast.Span, vm: *Vm, err: vm_module.Error) Error {
    switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Forbidden => return mc.fail(span, "code running at comptime can't {s}", .{vm.forbidden}),
        error.TooLong => return mc.fail(span, "this is still running after {d} million calls and loops at comptime; is there an endless loop?", .{vm_module.comptime_rounds / 1_000_000}),
        error.JavaThrow => {
            var text: std.Io.Writer.Allocating = .init(mc.c.arena);
            vm.describeThrown(&text.writer) catch return mc.fail(span, "this threw an exception at comptime", .{});
            return mc.fail(span, "this threw {s} at comptime", .{text.written()});
        },
        error.Parked, error.Deadlock => return mc.fail(span, "this waits for another thread, and comptime only has one", .{}),
        else => return mc.fail(span, "this can't run at comptime", .{}),
    }
}

fn snapshot(c: *Checker, reach: *const Reach, root: tir.Method) Error!tir.Program {
    const arena = c.arena;
    var methods: std.ArrayList(tir.Method) = .empty;
    try methods.appendSlice(arena, c.methods.items);
    for (methods.items, 0..) |*method, index| {
        if (method.body != .code or reach.methods.contains(@intCast(index))) continue;
        method.body = .unchecked;
        method.abstract = true;
    }
    const classes = try c.snapshotClasses();
    for (classes, 0..) |*class, id| if (!class.library) {
        class.static_init = try staticInitOf(c, reach, &methods, @intCast(id));
    };
    try methods.append(arena, root);
    return .{ .classes = classes, .methods = methods.items, .fields = c.fields.items };
}

fn staticInitOf(c: *Checker, reach: *const Reach, methods: *std.ArrayList(tir.Method), id: types.ClassId) Error!?tir.MethodId {
    const arena = c.arena;
    var calls: std.ArrayList(tir.Stmt) = .empty;
    for (c.classes.items[id].fields.items) |field_id| {
        if (!reach.fields.contains(field_id)) continue;
        const code = c.field_codes.get(field_id) orelse continue;
        const method_id: tir.MethodId = @intCast(methods.items.len);
        try methods.append(arena, staticMethod(id, code));
        const call = try arena.create(tir.Expr);
        call.* = .{ .type = .void, .span = no_span, .kind = .{ .call = .{ .method = method_id, .dispatch = .static, .receiver = null, .arguments = &.{} } } };
        try calls.append(arena, .{ .expr = call });
    }
    if (calls.items.len == 0) return null;
    try methods.append(arena, staticMethod(id, .{ .locals = &.{}, .param_count = 0, .statements = calls.items, .target_count = 0 }));
    return @intCast(methods.items.len - 1);
}

fn staticMethod(owner: types.ClassId, code: tir.Code) tir.Method {
    return .{
        .name = "<clinit>",
        .owner = owner,
        .kind = .static,
        .abstract = false,
        .private = true,
        .params = &.{},
        .return_type = .void,
        .body = .{ .code = code },
        .span = no_span,
    };
}

const Reach = struct {
    mc: *MethodChecker,
    span: ast.Span,
    checks_locals: bool,
    written: std.AutoHashMapUnmanaged(tir.LocalId, void) = .empty,
    methods: std.AutoHashMapUnmanaged(tir.MethodId, void) = .empty,
    fields: std.AutoHashMapUnmanaged(tir.FieldId, void) = .empty,
    created: std.AutoHashMapUnmanaged(types.ClassId, void) = .empty,
    initialized: std.AutoHashMapUnmanaged(types.ClassId, void) = .empty,
    virtual: std.AutoHashMapUnmanaged(tir.MethodId, void) = .empty,
    pending: std.ArrayList(tir.MethodId) = .empty,

    pub fn writes(reach: *Reach, local: tir.LocalId) Error!void {
        if (reach.checks_locals) try reach.written.put(reach.mc.c.arena, local, {});
    }

    pub fn reads(reach: *Reach, local: tir.LocalId, span: ast.Span) Error!void {
        if (!reach.checks_locals or reach.written.contains(local)) return;
        const name = reach.mc.locals.items[local].name;
        const shown = if (std.mem.startsWith(u8, name, "$")) "this value" else name;
        return reach.mc.fail(span, "{s} is only known when the program runs, so it can't be used at comptime", .{shown});
    }

    pub fn readsStatic(reach: *Reach, field_id: tir.FieldId) Error!void {
        const c = reach.mc.c;
        const owner = c.fields.items[field_id].owner;
        if (c.classes.items[owner].library) return reach.initialize(owner);
        if ((try reach.fields.getOrPut(c.arena, field_id)).found_existing) return;
        const code = try c.staticFieldCode(reach.mc, reach.span, field_id) orelse return;
        try reach.walkCode(code);
    }

    pub fn visit(reach: *Reach, value: *const tir.Expr) Error!void {
        const c = reach.mc.c;
        switch (value.kind) {
            .local => |local| try reach.reads(local, value.span),
            .call => |invocation| switch (invocation.dispatch) {
                .static, .special => {
                    try reach.method(invocation.method);
                    if (invocation.dispatch == .static) try reach.initialize(c.methods.items[invocation.method].owner);
                },
                .virtual, .interface => try reach.virtual.put(c.arena, invocation.method, {}),
            },
            .new_object => |new| {
                try reach.create(new.class);
                try reach.method(new.constructor);
            },
            .concat => try reach.virtual.put(c.arena, c.methodNamed(types.object_id, "toString"), {}),
            .compound_assign => |compound| {
                if (compound.boxing) |boxing| try reach.boxes(boxing);
                if (compound.concat) try reach.virtual.put(c.arena, c.methodNamed(types.object_id, "toString"), {});
            },
            .increment => |increment| if (increment.boxing) |boxing| try reach.boxes(boxing),
            .baked => |baked| for (baked.nodes) |node| switch (node) {
                .object => |object| try reach.create(object.type.class.id),
                .static => |field| try reach.readsStatic(field),
                else => {},
            },
            else => {},
        }
    }

    fn boxes(reach: *Reach, boxing: tir.Boxing) Error!void {
        try reach.method(boxing.box);
        try reach.method(boxing.unbox);
        try reach.initialize(reach.mc.c.methods.items[boxing.box].owner);
    }

    fn create(reach: *Reach, id: types.ClassId) Error!void {
        if ((try reach.created.getOrPut(reach.mc.c.arena, id)).found_existing) return;
        try reach.initialize(id);
    }

    fn initialize(reach: *Reach, id: types.ClassId) Error!void {
        const c = reach.mc.c;
        if (!c.classes.items[id].library) return;
        if ((try reach.initialized.getOrPut(c.arena, id)).found_existing) return;
        const class = c.classes.items[id];
        if (class.superclass) |super| try reach.initialize(super);
        if (class.origin) |origin| try reach.initialize(origin);
        try c.checkStaticInitOnce(id);
        if (c.classes.items[id].static_init) |init| try reach.method(init);
    }

    fn method(reach: *Reach, method_id: tir.MethodId) Error!void {
        const c = reach.mc.c;
        if ((try reach.methods.getOrPut(c.arena, method_id)).found_existing) return;
        if (c.checking.contains(method_id)) {
            return reach.mc.fail(reach.span, "this needs {s}(), which is still being checked itself", .{c.methods.items[method_id].name});
        }
        try reach.pending.append(c.arena, method_id);
    }

    fn drain(reach: *Reach) Error!void {
        const c = reach.mc.c;
        for (checker_module.runtimeRoots(c)) |method_id| try reach.method(method_id);
        for (c.classes.items, 0..) |class, id| {
            if (class.library and c.isThrowableClass(@intCast(id))) try reach.create(@intCast(id));
        }
        try reach.create(types.string_id);
        while (true) {
            while (reach.pending.pop()) |method_id| {
                try c.checkMethod(method_id);
                const body = c.methods.items[method_id].body;
                if (body == .code) try reach.walkCode(body.code);
            }
            try reach.resolveVirtual();
            if (reach.pending.items.len == 0) return;
        }
    }

    fn walkCode(reach: *Reach, code: tir.Code) Error!void {
        const checked = reach.checks_locals;
        reach.checks_locals = false;
        defer reach.checks_locals = checked;
        try walk.statements(reach, code.statements);
    }

    fn resolveVirtual(reach: *Reach) Error!void {
        const c = reach.mc.c;
        var ancestors: std.AutoHashMapUnmanaged(types.ClassId, void) = .empty;
        var created = reach.created.keyIterator();
        while (created.next()) |id| {
            try ancestors.put(c.arena, id.*, {});
            for (try c.ancestorsOf(id.*)) |ancestor| try ancestors.put(c.arena, ancestor, {});
        }
        for (0..c.methods.items.len) |index| {
            const candidate = c.methods.items[index];
            if (candidate.kind != .instance or candidate.abstract or !ancestors.contains(candidate.owner)) continue;
            if (reach.methods.contains(@intCast(index)) or !reach.mayBeCalled(@intCast(index), ancestors)) continue;
            if (c.checking.contains(@intCast(index))) continue;
            try reach.method(@intCast(index));
        }
    }

    fn mayBeCalled(reach: *const Reach, method_id: tir.MethodId, ancestors: std.AutoHashMapUnmanaged(types.ClassId, void)) bool {
        const c = reach.mc.c;
        if (reach.virtual.contains(method_id)) return true;
        const candidate = c.methods.items[method_id];
        for (candidate.overrides) |overridden| if (reach.virtual.contains(overridden)) return true;
        var called = reach.virtual.keyIterator();
        while (called.next()) |id| {
            const target = c.methods.items[id.*];
            if (!std.mem.eql(u8, target.name, candidate.name) or target.params.len != candidate.params.len) continue;
            if (checker_module.sameTypes(target.params, candidate.params)) return true;
            var owners = ancestors.keyIterator();
            while (owners.next()) |owner| for (c.classes.items[owner.*].implementations.items) |entry| {
                if (entry.interface_method == id.* and entry.method == method_id) return true;
            };
        }
        return false;
    }
};

const Baker = struct {
    mc: *MethodChecker,
    span: ast.Span,
    program: tir.Program,
    vm: *Vm,
    nodes: std.ArrayList(tir.Baked.Node) = .empty,
    seen: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    statics: std.AutoHashMapUnmanaged(u32, tir.FieldId) = .empty,

    fn refuse(b: *Baker, what: []const u8) Error {
        return b.mc.fail(b.span, "the result holds {s}, which can't be kept after comptime", .{what});
    }

    fn typeOf(b: *Baker, id: u32) Error!Type {
        const arena = b.mc.c.arena;
        const class = b.vm.classes.items[id];
        if (class.base) |base| {
            const args = try arena.alloc(Type, class.args.len);
            for (class.args, args) |arg, *slot| slot.* = try b.typeOf(arg);
            return .{ .class = .{ .id = base, .args = args } };
        }
        if (class.kind != .array) return Type.of(id);
        const element = try arena.create(Type);
        element.* = if (class.element_class) |inner| try b.typeOf(inner) else switch (class.element.?) {
            .ref => unreachable,
            inline else => |kind| @unionInit(Type, @tagName(kind), {}),
        };
        return .{ .array = element };
    }

    fn reference(b: *Baker, ref: u32) Error!?u32 {
        const arena = b.mc.c.arena;
        if (ref == 0) return null;
        if (b.seen.get(ref)) |existing| return existing;
        const index: u32 = @intCast(b.nodes.items.len);
        try b.seen.put(arena, ref, index);
        try b.nodes.append(arena, .{ .string = &.{} });
        const node = try b.describe(ref);
        b.nodes.items[index] = node;
        return index;
    }

    fn describe(b: *Baker, ref: u32) Error!tir.Baked.Node {
        const c = b.mc.c;
        const heap = &b.vm.heap;
        const header = heap.header(ref);
        if (header.class == types.string_id) return .{ .string = try c.arena.dupe(u16, heap.stringUnits(ref)) };
        if (header.hash != 0) return b.refuse("something hashed by its identity, like an enum or a plain object used as a HashMap key");
        if (b.statics.get(ref)) |field| return .{ .static = field };
        const class = b.vm.classes.items[header.class];
        const t = try b.typeOf(header.class);
        if (class.kind == .array) return b.array(ref, class, t);
        if (b.vm.program.well_known.class_class == header.class) return b.refuse("a Class");
        if (c.isThrowableClass(t.class.id)) return b.refuse("an exception");
        var fields: std.ArrayList(tir.Baked.FieldValue) = .empty;
        var current: ?types.ClassId = t.class.id;
        while (current) |id| : (current = b.program.classes[id].superclass) {
            for (b.program.classes[id].fields) |field_id| {
                const field = b.program.fields[field_id];
                if (field.static) continue;
                const bytes = heap.bytes(ref) + b.vm.program.field_offsets[field_id];
                const kind = lower.elementKind(field.type);
                try fields.append(c.arena, .{
                    .field = field_id,
                    .value = if (kind == .ref) .{ .node = try b.reference(std.mem.readInt(u32, bytes[0..4], .little)) } else .{ .bits = readBits(bytes, kind) },
                });
            }
        }
        return .{ .object = .{ .type = t, .fields = fields.items } };
    }

    fn array(b: *Baker, ref: u32, class: bytecode.Class, t: Type) Error!tir.Baked.Node {
        const arena = b.mc.c.arena;
        const length = b.vm.heap.arrayLength(ref);
        const kind = class.element.?;
        if (kind != .ref) {
            return .{ .bytes = .{ .type = t, .length = length, .bytes = try arena.dupe(u8, b.vm.heap.arrayElements(ref)[0 .. length * kind.size()]) } };
        }
        const items = try arena.alloc(?u32, length);
        for (items, 0..) |*slot, index| {
            slot.* = try b.reference(std.mem.readInt(u32, b.vm.heap.arrayElements(ref)[index * 4 ..][0..4], .little));
        }
        return .{ .refs = .{ .type = t, .items = items } };
    }
};

fn readBits(bytes: [*]const u8, kind: bytecode.ElementKind) u64 {
    return switch (kind) {
        .boolean => bytes[0],
        .byte => vm_module.fromI32(@as(i8, @bitCast(bytes[0]))),
        .short => vm_module.fromI32(std.mem.readInt(i16, bytes[0..2], .little)),
        .char => std.mem.readInt(u16, bytes[0..2], .little),
        .int => vm_module.fromI32(std.mem.readInt(i32, bytes[0..4], .little)),
        .float, .ref => std.mem.readInt(u32, bytes[0..4], .little),
        .long, .double => std.mem.readInt(u64, bytes[0..8], .little),
    };
}

fn bake(mc: *MethodChecker, value: *const tir.Expr, program: tir.Program, vm: *Vm, bits: u64) Error!*const tir.Expr {
    if (value.type.isPrimitive()) return primitive(mc, value.span, value.type, bits);
    var baker: Baker = .{ .mc = mc, .span = value.span, .program = program, .vm = vm };
    for (program.fields, 0..) |field, id| {
        if (!field.static or !mc.c.field_final.items[id] or field.type.isPrimitive()) continue;
        const ref: u32 = @truncate(vm.statics[id]);
        if (ref != 0) try baker.statics.put(mc.c.arena, ref, @intCast(id));
    }
    const root = try baker.reference(@truncate(bits)) orelse return mc.create(tir.Expr{ .type = value.type, .span = value.span, .kind = .{ .constant = .null } });
    return nodeExpression(mc, value.span, value.type, baker.nodes.items, root);
}

pub fn nodeExpression(mc: *MethodChecker, span: ast.Span, t: Type, nodes: []const tir.Baked.Node, root: u32) Error!*const tir.Expr {
    return switch (nodes[root]) {
        .string => |units| mc.create(tir.Expr{ .type = t, .span = span, .kind = .{ .constant = .{ .string = units } } }),
        .static => |field| mc.makeExpr(span, t, .{ .static_field = field }),
        else => mc.makeExpr(span, t, .{ .baked = try mc.create(tir.Baked{ .nodes = nodes, .root = root }) }),
    };
}

pub fn primitive(mc: *MethodChecker, span: ast.Span, t: Type, bits: u64) Error!*const tir.Expr {
    const constant: tir.Constant = switch (t) {
        .boolean => .{ .boolean = bits != 0 },
        .char => .{ .char = @truncate(bits) },
        .byte, .short, .int => .{ .int = vm_module.asI32(bits) },
        .long => .{ .long = vm_module.asI64(bits) },
        .float => .{ .float = vm_module.asF32(bits) },
        .double => .{ .double = vm_module.asF64(bits) },
        else => unreachable,
    };
    return mc.create(tir.Expr{ .type = t, .span = span, .kind = .{ .constant = constant } });
}

pub const Elements = struct {
    type: Type,
    values: []const *const tir.Expr,
};

pub fn elementsOf(mc: *MethodChecker, list: *const tir.Expr, element_type: Type) Error!?[]const *const tir.Expr {
    if (list.kind != .baked) return null;
    const baked = list.kind.baked;
    const arena = mc.c.arena;
    switch (baked.nodes[baked.root]) {
        .bytes => |bytes| {
            const kind = lower.elementKind(element_type);
            const values = try arena.alloc(*const tir.Expr, bytes.length);
            for (values, 0..) |*slot, index| slot.* = try primitive(mc, list.span, element_type, readBits(bytes.bytes.ptr + index * kind.size(), kind));
            return values;
        },
        .refs => |refs| {
            const values = try arena.alloc(*const tir.Expr, refs.items.len);
            for (refs.items, values) |item, *slot| slot.* = try elementExpression(mc, list.span, element_type, baked.nodes, item);
            return values;
        },
        else => return null,
    }
}

fn elementExpression(mc: *MethodChecker, span: ast.Span, t: Type, nodes: []const tir.Baked.Node, item: ?u32) Error!*const tir.Expr {
    const index = item orelse return mc.create(tir.Expr{ .type = t, .span = span, .kind = .{ .constant = .null } });
    if (!t.isPrimitive()) return nodeExpression(mc, span, t, nodes, index);
    return primitive(mc, span, t, nodes[index].object.fields[0].value.bits);
}
