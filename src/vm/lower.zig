const std = @import("std");
const natives = @import("natives.zig");
const types = @import("../check/types.zig");
const tir = @import("../check/tir.zig");
const bytecode = @import("bytecode.zig");

const Allocator = std.mem.Allocator;
const Type = tir.Type;
const Reg = bytecode.Reg;
const Op = bytecode.Op;
const Instr = bytecode.Instr;
const ElementKind = bytecode.ElementKind;

pub fn lower(arena: Allocator, program: tir.Program, main: tir.MethodId) Allocator.Error!bytecode.Program {
    var lowering = try Lowering.init(arena, program);
    const functions = try lowering.lowerFrom(0, 0);
    const well_known = try lowering.wellKnown();
    return lowering.finish(functions, well_known, main);
}

pub const Image = struct {
    classes: []const bytecode.Class,
    functions: []const bytecode.Function,
    strings: []const []const u16,
    baked: []const bytecode.Baked,
    field_offsets: []const u32,
    method_slots: []const ?u32,
    array_classes: []const Named,
    instantiations: []const Named,
    vars: []const VarIndex,
    var_count: u32,
    well_known: bytecode.WellKnown,
    bodies: []const u8 = "",

    pub const Named = struct {
        name: []const u8,
        class: u32,
    };

    pub const VarIndex = struct {
        variable: u32,
        index: u32,
    };
};

pub fn lowerLibrary(arena: Allocator, program: tir.Program, var_ids: *const std.AutoHashMapUnmanaged(*const types.TypeVar, u32)) Allocator.Error!Image {
    var lowering = try Lowering.init(arena, program);
    const functions = try lowering.lowerFrom(0, 0);
    const well_known = try lowering.wellKnown();
    var vars: std.ArrayList(Image.VarIndex) = .empty;
    var entries = lowering.var_indices.iterator();
    while (entries.next()) |entry| if (var_ids.get(entry.key_ptr.*)) |id| try vars.append(arena, .{ .variable = id, .index = entry.value_ptr.* });
    return .{
        .classes = lowering.classes.items,
        .functions = functions,
        .strings = lowering.strings.list.items,
        .baked = lowering.baked.items,
        .field_offsets = lowering.field_offsets,
        .method_slots = lowering.method_slots,
        .array_classes = try namedEntries(arena, lowering.array_classes),
        .instantiations = try namedEntries(arena, lowering.instantiations),
        .vars = vars.items,
        .var_count = lowering.var_count,
        .well_known = well_known,
    };
}

fn namedEntries(arena: Allocator, map: std.StringHashMapUnmanaged(u32)) Allocator.Error![]const Image.Named {
    const named = try arena.alloc(Image.Named, map.count());
    var entries = map.iterator();
    var index: usize = 0;
    while (entries.next()) |entry| : (index += 1) named[index] = .{ .name = entry.key_ptr.*, .class = entry.value_ptr.* };
    return named;
}

pub fn lowerResumed(arena: Allocator, program: tir.Program, main: tir.MethodId, image: *const Image, library_vars: []const ?*types.TypeVar) Allocator.Error!bytecode.Program {
    var lowering = try Lowering.init(arena, program);
    @memcpy(lowering.classes.items[0..image.classes.len], image.classes);
    @memset(lowering.states[0..image.classes.len], .done);
    @memcpy(lowering.field_offsets[0..image.field_offsets.len], image.field_offsets);
    @memcpy(lowering.method_slots[0..image.method_slots.len], image.method_slots);
    lowering.prefix_classes = @intCast(image.classes.len);
    try lowering.strings.list.appendSlice(arena, image.strings);
    for (image.strings, 0..) |units, index| try lowering.strings.index.put(arena, std.mem.sliceAsBytes(units), @intCast(index));
    try lowering.baked.appendSlice(arena, image.baked);
    for (image.array_classes) |entry| try lowering.array_classes.put(arena, entry.name, entry.class);
    for (image.instantiations) |entry| try lowering.instantiations.put(arena, entry.name, entry.class);
    for (image.vars) |entry| if (library_vars[entry.variable]) |variable| try lowering.var_indices.put(arena, variable, entry.index);
    lowering.var_count = image.var_count;
    const functions = try lowering.lowerFrom(@intCast(image.classes.len), @intCast(image.functions.len));
    @memcpy(functions[0..image.functions.len], image.functions);
    var lowered = lowering.finish(functions, image.well_known, main);
    lowered.bodies = image.bodies;
    return lowered;
}

fn placeholder(method: tir.Method, native: ?natives.Native) bytecode.Function {
    return .{
        .name = method.name,
        .class = method.owner,
        .code = &.{},
        .constants = &.{},
        .handlers = &.{},
        .register_count = 0,
        .param_count = @intCast(method.params.len + @intFromBool(method.kind != .static)),
        .native = native,
        .abstract = method.abstract,
        .instance = method.kind != .static,
    };
}

pub fn elementKind(t: Type) ElementKind {
    return switch (t) {
        .boolean => .boolean,
        .byte => .byte,
        .short => .short,
        .char => .char,
        .int => .int,
        .float => .float,
        .long => .long,
        .double => .double,
        .null, .class, .array, .type_var => .ref,
        .wildcard => unreachable,
        .void => unreachable,
    };
}

const StringPool = struct {
    arena: Allocator,
    list: std.ArrayList([]const u16) = .empty,
    index: std.StringHashMapUnmanaged(u32) = .empty,

    fn intern(pool: *StringPool, units: []const u16) Allocator.Error!u32 {
        const key = std.mem.sliceAsBytes(units);
        const entry = try pool.index.getOrPut(pool.arena, key);
        if (!entry.found_existing) {
            entry.value_ptr.* = @intCast(pool.list.items.len);
            try pool.list.append(pool.arena, units);
        }
        return entry.value_ptr.*;
    }
};

const BuildState = enum { pending, building, done };

const Lowering = struct {
    arena: Allocator,
    program: tir.Program,
    strings: StringPool,
    baked: std.ArrayList(bytecode.Baked) = .empty,
    baked_indices: std.AutoHashMapUnmanaged(*const tir.Baked, u32) = .empty,
    classes: std.ArrayList(bytecode.Class) = .empty,
    states: []BuildState,
    array_classes: std.StringHashMapUnmanaged(u32) = .empty,
    instantiations: std.StringHashMapUnmanaged(u32) = .empty,
    var_indices: std.AutoHashMapUnmanaged(*const types.TypeVar, u32) = .empty,
    field_offsets: []u32,
    method_slots: []?u32,
    prefix_classes: u32 = 0,
    var_count: u32 = 0,

    fn init(arena: Allocator, program: tir.Program) Allocator.Error!Lowering {
        const states = try arena.alloc(BuildState, program.classes.len);
        @memset(states, .pending);
        const field_offsets = try arena.alloc(u32, program.fields.len);
        @memset(field_offsets, 0);
        const method_slots = try arena.alloc(?u32, program.methods.len);
        @memset(method_slots, null);
        var lowering: Lowering = .{
            .arena = arena,
            .program = program,
            .strings = .{ .arena = arena },
            .states = states,
            .field_offsets = field_offsets,
            .method_slots = method_slots,
        };
        try lowering.classes.resize(arena, program.classes.len);
        return lowering;
    }

    fn lowerFrom(l: *Lowering, first_class: u32, first_method: u32) Allocator.Error![]bytecode.Function {
        for (first_class..l.program.classes.len) |id| try l.buildClass(@intCast(id));
        for (first_class..l.program.classes.len) |id| try l.buildTemplates(@intCast(id));
        const functions = try l.arena.alloc(bytecode.Function, l.program.methods.len);
        for (l.program.methods[first_method..], functions[first_method..]) |method, *function| {
            function.* = switch (method.body) {
                .code => |code| try l.lowerMethod(method, code),
                .native => placeholder(method, try l.nativeBinding(method)),
                .unchecked => placeholder(method, null),
            };
        }
        return functions;
    }

    fn finish(l: *Lowering, functions: []bytecode.Function, well_known: bytecode.WellKnown, main: tir.MethodId) bytecode.Program {
        return .{
            .functions = functions,
            .classes = l.classes.items,
            .strings = l.strings.list.items,
            .baked = l.baked.items,
            .field_offsets = l.field_offsets,
            .static_count = @intCast(l.program.fields.len),
            .main = main,
            .main_takes_args = l.program.methods[main].params.len == 1,
            .well_known = well_known,
        };
    }

    fn staticInitOf(l: *const Lowering, id: tir.ClassId) ?u32 {
        return if (id < l.prefix_classes) l.classes.items[id].static_init else l.program.classes[id].static_init;
    }

    fn superclassOf(l: *const Lowering, id: tir.ClassId) ?tir.ClassId {
        return if (id < l.prefix_classes) l.classes.items[id].superclass else l.program.classes[id].superclass;
    }

    fn sameSignature(l: *const Lowering, a: tir.MethodId, b: tir.MethodId) bool {
        const first = l.program.methods[a];
        const second = l.program.methods[b];
        if (!std.mem.eql(u8, first.name, second.name) or first.params.len != second.params.len) return false;
        for (first.params, second.params) |x, y| if (!x.eql(y)) return false;
        return true;
    }

    fn buildClass(l: *Lowering, id: tir.ClassId) Allocator.Error!void {
        switch (l.states[id]) {
            .done, .building => return,
            .pending => {},
        }
        l.states[id] = .building;
        const class = l.program.classes[id];
        if (class.superclass) |super| try l.buildClass(super);
        for (class.interfaces) |iface| try l.buildClass(iface);
        const super_class: ?bytecode.Class = if (class.superclass) |super| l.classes.items[super] else null;

        var size: u32 = if (super_class) |super| super.instance_size else 8;
        var ref_offsets: std.ArrayList(u32) = .empty;
        if (super_class) |super| try ref_offsets.appendSlice(l.arena, super.ref_offsets);
        var field_size: u32 = 8;
        while (field_size >= 1) : (field_size /= 2) {
            for (class.fields) |field_id| {
                const field = l.program.fields[field_id];
                if (field.static or elementKind(field.type).size() != field_size) continue;
                size = std.mem.alignForward(u32, size, field_size);
                l.field_offsets[field_id] = size;
                if (elementKind(field.type) == .ref) try ref_offsets.append(l.arena, size);
                size += field_size;
            }
        }

        var vtable: std.ArrayList(u32) = .empty;
        if (super_class) |super| try vtable.appendSlice(l.arena, super.vtable);
        if (class.kind == .class) {
            for (class.methods) |method_id| {
                const method = l.program.methods[method_id];
                if (method.kind != .instance or method.private) continue;
                const slot = for (vtable.items, 0..) |existing, index| {
                    if (l.sameSignature(existing, method_id) or std.mem.indexOfScalar(u32, method.overrides, existing) != null) break index;
                } else blk: {
                    try vtable.append(l.arena, method_id);
                    break :blk vtable.items.len - 1;
                };
                vtable.items[slot] = method_id;
                l.method_slots[method_id] = @intCast(slot);
            }
        }

        var interfaces: std.ArrayList(u32) = .empty;
        if (super_class) |super| try interfaces.appendSlice(l.arena, super.interfaces);
        for (class.interfaces) |iface| {
            try appendUnique(l.arena, &interfaces, iface);
            for (l.classes.items[iface].interfaces) |inherited| try appendUnique(l.arena, &interfaces, inherited);
        }

        var itable: std.ArrayList(bytecode.ItableEntry) = .empty;
        if (class.kind == .class) {
            for (interfaces.items) |iface| {
                for (l.program.classes[iface].methods) |interface_method| {
                    if (l.program.methods[interface_method].kind != .instance) continue;
                    const implementation = implementationIn(class.implementations, interface_method) orelse
                        l.findImplementation(vtable.items, interfaces.items, interface_method);
                    try itable.append(l.arena, .{ .method = interface_method, .function = implementation });
                }
            }
        }

        l.classes.items[id] = .{
            .frame = try l.frameOf(class),
            .name = class.binary_name,
            .simple_name = class.name,
            .source_path = class.source_path,
            .source_text = class.source_text,
            .static_init = class.static_init,
            .kind = if (class.kind == .interface) .interface else .class,
            .superclass = class.superclass,
            .interfaces = interfaces.items,
            .instance_size = std.mem.alignForward(u32, size, 8),
            .ref_offsets = ref_offsets.items,
            .vtable = vtable.items,
            .itable = itable.items,
            .element = null,
            .element_class = null,
            .param_count = @intCast(class.type_params.len),
            .origin = class.origin,
        };
        l.states[id] = .done;
    }

    fn findImplementation(l: *const Lowering, vtable: []const u32, interfaces: []const u32, interface_method: tir.MethodId) u32 {
        for (vtable) |method_id| {
            if (l.sameSignature(method_id, interface_method) and !l.program.methods[method_id].abstract) return method_id;
        }
        for (interfaces) |iface| {
            for (l.program.classes[iface].methods) |method_id| {
                if (l.sameSignature(method_id, interface_method) and !l.program.methods[method_id].abstract) return method_id;
            }
        }
        return interface_method;
    }

    fn descriptor(l: *Lowering, t: Type) Allocator.Error![]const u8 {
        return switch (t) {
            .boolean => "Z",
            .byte => "B",
            .short => "S",
            .char => "C",
            .int => "I",
            .long => "J",
            .float => "F",
            .double => "D",
            .class => |class_type| {
                if (class_type.args.len == 0) return std.fmt.allocPrint(l.arena, "L{s};", .{l.program.classes[class_type.id].binary_name});
                var text: std.ArrayList(u8) = .empty;
                try text.print(l.arena, "L{s}<", .{l.program.classes[class_type.id].binary_name});
                for (class_type.args) |arg| try text.appendSlice(l.arena, try l.descriptor(arg));
                try text.appendSlice(l.arena, ">;");
                return text.items;
            },
            .type_var, .wildcard => "Ljava.lang.Object;",
            .array => |element| std.fmt.allocPrint(l.arena, "[{s}", .{try l.descriptor(element.*)}),
            else => unreachable,
        };
    }

    fn runtimeClass(l: *Lowering, t: Type) Allocator.Error!u32 {
        return switch (t) {
            .class => |class_type| l.instantiationClass(class_type),
            .array => |element| l.arrayClass(element.*),
            .type_var, .wildcard => types.object_id,
            else => unreachable,
        };
    }

    fn instantiationClass(l: *Lowering, class_type: types.ClassType) Allocator.Error!u32 {
        if (class_type.args.len == 0) return class_type.id;
        for (class_type.args) |arg| if (arg == .wildcard or arg == .type_var) return class_type.id;
        const key = try l.descriptor(.{ .class = class_type });
        if (l.instantiations.get(key)) |existing| return existing;
        const args = try l.arena.alloc(u32, class_type.args.len);
        for (class_type.args, args) |arg, *slot| slot.* = try l.runtimeClass(arg);
        var instantiation = l.classes.items[class_type.id];
        instantiation.base = class_type.id;
        instantiation.args = args;
        const id: u32 = @intCast(l.classes.items.len);
        try l.classes.append(l.arena, instantiation);
        try l.instantiations.put(l.arena, key, id);
        return id;
    }

    fn variableIndex(l: *Lowering, variable: *const types.TypeVar) Allocator.Error!u32 {
        const entry = try l.var_indices.getOrPut(l.arena, variable);
        if (!entry.found_existing) {
            entry.value_ptr.* = l.var_count;
            l.var_count += 1;
        }
        return entry.value_ptr.*;
    }

    fn buildTemplates(l: *Lowering, id: tir.ClassId) Allocator.Error!void {
        const class = l.program.classes[id];
        const templates = try l.arena.alloc(bytecode.VarTemplate, class.var_types.len);
        for (class.var_types, templates) |entry, *slot| {
            slot.* = .{ .variable = try l.variableIndex(entry.variable), .template = try l.template(entry.type, class.type_params) };
        }
        l.classes.items[id].templates = templates;
    }

    fn template(l: *Lowering, t: Type, params: []const *const types.TypeVar) Allocator.Error!bytecode.Template {
        switch (t) {
            .type_var => |variable| {
                const index = std.mem.indexOfScalar(*const types.TypeVar, params, variable) orelse return .{ .fixed = types.object_id };
                return .{ .param = @intCast(index) };
            },
            .class => |class_type| {
                var dynamic = false;
                for (class_type.args) |arg| if (mentionsAny(arg)) {
                    dynamic = true;
                };
                if (!dynamic) return .{ .fixed = try l.runtimeClass(t) };
                const args = try l.arena.alloc(bytecode.Template, class_type.args.len);
                for (class_type.args, args) |arg, *slot| slot.* = try l.template(arg, params);
                return .{ .instantiate = .{ .class = class_type.id, .args = args } };
            },
            .array => |element| {
                if (!mentionsAny(element.*)) return .{ .fixed = try l.runtimeClass(t) };
                const inner = try l.arena.create(bytecode.Template);
                inner.* = try l.template(element.*, params);
                return .{ .array = inner };
            },
            else => return .{ .fixed = types.object_id },
        }
    }

    fn frameOf(l: *Lowering, class: tir.Class) Allocator.Error!bytecode.Frame {
        const lambda = class.lambda orelse return .own;
        if (lambda.reference) return .hidden;
        var earlier: std.ArrayList(u32) = .empty;
        for (l.program.classes) |other| {
            const sibling = other.lambda orelse continue;
            if (sibling.reference or sibling.outer != lambda.outer or !std.mem.eql(u8, sibling.method, lambda.method)) continue;
            if (sibling.offset < lambda.offset and std.mem.indexOfScalar(u32, earlier.items, sibling.offset) == null) try earlier.append(l.arena, sibling.offset);
        }
        return .{ .lambda = .{
            .class = l.program.classes[lambda.outer].binary_name,
            .method = try std.fmt.allocPrint(l.arena, "lambda${s}${d}", .{ lambda.method, earlier.items.len }),
        } };
    }

    fn arrayClass(l: *Lowering, element: Type) Allocator.Error!u32 {
        const name = try std.fmt.allocPrint(l.arena, "[{s}", .{try l.descriptor(element)});
        if (l.array_classes.get(name)) |existing| return existing;
        const element_class: ?u32 = if (element.isReference()) try l.runtimeClass(element) else null;
        const object = l.classes.items[types.object_id];
        const id: u32 = @intCast(l.classes.items.len);
        try l.classes.append(l.arena, .{
            .name = name,
            .simple_name = name,
            .source_path = null,
            .static_init = null,
            .kind = .array,
            .superclass = types.object_id,
            .interfaces = &.{},
            .instance_size = bytecode.array_header_size,
            .ref_offsets = &.{},
            .vtable = object.vtable,
            .itable = &.{},
            .element = elementKind(element),
            .element_class = element_class,
        });
        try l.array_classes.put(l.arena, name, id);
        return id;
    }

    fn classNamed(l: *const Lowering, binary_name: []const u8) u32 {
        for (l.program.classes, 0..) |class, id| {
            if (std.mem.eql(u8, class.binary_name, binary_name)) return @intCast(id);
        }
        std.debug.panic("runtime library class {s} is missing", .{binary_name});
    }

    fn fieldOffset(l: *const Lowering, class: u32, name: []const u8) u32 {
        for (l.program.classes[class].fields) |field_id| {
            if (std.mem.eql(u8, l.program.fields[field_id].name, name)) return l.field_offsets[field_id];
        }
        std.debug.panic("runtime library field {s} is missing", .{name});
    }

    fn methodNamed(l: *const Lowering, class: u32, name: []const u8) u32 {
        for (l.program.classes[class].methods) |method_id| {
            if (std.mem.eql(u8, l.program.methods[method_id].name, name)) return method_id;
        }
        std.debug.panic("runtime library method {s} is missing", .{name});
    }

    fn wellKnown(l: *Lowering) Allocator.Error!bytecode.WellKnown {
        const throwable = l.classNamed("java.lang.Throwable");
        const class_class = l.classNamed("java.lang.Class");
        const thread = l.classNamed("java.lang.Thread");
        return .{
            .arithmetic_exception = l.classNamed("java.lang.ArithmeticException"),
            .null_pointer_exception = l.classNamed("java.lang.NullPointerException"),
            .array_index_exception = l.classNamed("java.lang.ArrayIndexOutOfBoundsException"),
            .string_index_exception = l.classNamed("java.lang.StringIndexOutOfBoundsException"),
            .negative_array_size_exception = l.classNamed("java.lang.NegativeArraySizeException"),
            .class_cast_exception = l.classNamed("java.lang.ClassCastException"),
            .array_store_exception = l.classNamed("java.lang.ArrayStoreException"),
            .abstract_method_error = l.classNamed("java.lang.AbstractMethodError"),
            .stack_overflow_error = l.classNamed("java.lang.StackOverflowError"),
            .throwable_message_offset = l.fieldOffset(throwable, "message"),
            .throwable_backtrace_offset = l.fieldOffset(throwable, "backtrace"),
            .int_array_class = try l.arrayClass(.int),
            .byte_array_class = try l.arrayClass(.byte),
            .string_array_class = try l.arrayClass(Type.of(types.string_id)),
            .describe_function = l.methodNamed(l.classNamed("java.lang.JavaiRuntime"), "describe"),
            .trace_function = l.methodNamed(l.classNamed("java.lang.JavaiRuntime"), "trace"),
            .class_class = class_class,
            .class_id_offset = l.fieldOffset(class_class, "id"),
            .thread_entry_function = l.methodNamed(l.classNamed("java.lang.JavaiRuntime"), "runThread"),
            .thread_name_offset = l.fieldOffset(thread, "name"),
            .thread_daemon_offset = l.fieldOffset(thread, "daemon"),
        };
    }

    fn nativeBinding(l: *Lowering, method: tir.Method) Allocator.Error!natives.Native {
        var signature: std.Io.Writer.Allocating = .init(l.arena);
        const w = &signature.writer;
        w.print("{s}.{s}(", .{ l.program.classes[method.owner].binary_name, method.name }) catch return error.OutOfMemory;
        for (method.params, 0..) |param, index| {
            if (index > 0) w.writeByte(',') catch return error.OutOfMemory;
            l.writeTypeName(w, param) catch return error.OutOfMemory;
        }
        w.writeByte(')') catch return error.OutOfMemory;
        return std.meta.stringToEnum(natives.Native, signature.written()) orelse
            std.debug.panic("native method {s} has no binding", .{signature.written()});
    }

    fn writeTypeName(l: *const Lowering, w: *std.Io.Writer, t: Type) std.Io.Writer.Error!void {
        switch (t) {
            .class => |class_type| try w.writeAll(l.program.classes[class_type.id].binary_name),
            .array => |element| {
                try l.writeTypeName(w, element.*);
                try w.writeAll("[]");
            },
            .type_var => |variable| if (variable.bounds.len > 0) try l.writeTypeName(w, variable.bounds[0]) else try w.writeAll("java.lang.Object"),
            else => try w.writeAll(@tagName(t)),
        }
    }

    fn bakedValue(l: *Lowering, value: *const tir.Baked) Allocator.Error!u32 {
        if (l.baked_indices.get(value)) |existing| return existing;
        const nodes = try l.arena.alloc(bytecode.Baked.Node, value.nodes.len);
        for (value.nodes, nodes) |node, *slot| slot.* = switch (node) {
            .string => |units| .{ .string = units },
            .static => |field| .{ .static = field },
            .bytes => |bytes| .{ .bytes = .{ .class = try l.runtimeClass(bytes.type), .length = bytes.length, .bytes = bytes.bytes } },
            .refs => |refs| .{ .refs = .{ .class = try l.runtimeClass(refs.type), .items = refs.items } },
            .object => |object| blk: {
                const slots = try l.arena.alloc(bytecode.Baked.Slot, object.fields.len);
                for (object.fields, slots) |entry, *target| target.* = .{
                    .offset = l.field_offsets[entry.field],
                    .size = @intCast(elementKind(l.program.fields[entry.field].type).size()),
                    .value = switch (entry.value) {
                        .bits => |bits| .{ .bits = bits },
                        .node => |index| .{ .node = index },
                    },
                };
                break :blk .{ .object = .{ .class = try l.runtimeClass(object.type), .slots = slots } };
            },
        };
        try l.baked.append(l.arena, .{ .nodes = nodes, .root = value.root });
        const index: u32 = @intCast(l.baked.items.len - 1);
        try l.baked_indices.put(l.arena, value, index);
        return index;
    }

    fn lowerMethod(l: *Lowering, method: tir.Method, code: tir.Code) Allocator.Error!bytecode.Function {
        const targets = try l.arena.alloc(Target, code.target_count);
        for (targets) |*target| target.* = .{};
        const local_count: Reg = @intCast(code.locals.len);
        var builder: Builder = .{
            .l = l,
            .owner = method.owner,
            .locals = code.locals,
            .targets = targets,
            .next_reg = local_count,
            .max_reg = local_count,
        };
        for (code.statements) |statement| try builder.lowerStmt(statement);
        try builder.emit(.{ .op = .ret_void });
        return .{
            .name = method.name,
            .class = method.owner,
            .code = builder.code.items,
            .constants = builder.constants.items,
            .handlers = builder.handlers.items,
            .register_count = builder.max_reg,
            .param_count = @intCast(code.param_count),
            .native = null,
            .abstract = false,
            .instance = method.kind != .static,
            .marks = if (method.generated) &.{} else builder.marks.items,
        };
    }
};

fn isDynamic(runtime: ?tir.RuntimeType) bool {
    const known = runtime orelse return false;
    return known != .fixed;
}

fn mentionsAny(t: Type) bool {
    return switch (t) {
        .type_var => true,
        .class => |class_type| for (class_type.args) |arg| {
            if (mentionsAny(arg)) break true;
        } else false,
        .array => |element| mentionsAny(element.*),
        .wildcard => |wildcard| wildcard.kind != .unbounded and mentionsAny(wildcard.bound),
        else => false,
    };
}

fn implementationIn(implementations: []const tir.Implementation, interface_method: tir.MethodId) ?u32 {
    for (implementations) |entry| if (entry.interface_method == interface_method) return entry.method;
    return null;
}

fn appendUnique(arena: Allocator, list: *std.ArrayList(u32), value: u32) Allocator.Error!void {
    if (std.mem.indexOfScalar(u32, list.items, value) == null) try list.append(arena, value);
}

const Target = struct {
    breaks: std.ArrayList(u32) = .empty,
    continues: std.ArrayList(u32) = .empty,
    finally_depth: usize = 0,
    result: ?Reg = null,
};

const Repr = enum { i32, i64, f32, f64, ref };

fn reprOf(t: Type) Repr {
    return switch (t) {
        .boolean, .byte, .short, .char, .int => .i32,
        .long => .i64,
        .float => .f32,
        .double => .f64,
        .null, .class, .array, .type_var => .ref,
        .wildcard => unreachable,
        .void => unreachable,
    };
}

const Place = union(enum) {
    local: Reg,
    static_field: tir.FieldId,
    field: struct { object: Reg, field: tir.FieldId },
    index: struct { array: Reg, index: Reg },
};

const Builder = struct {
    l: *Lowering,
    owner: tir.ClassId,
    locals: []const tir.Local,
    targets: []Target,
    code: std.ArrayList(Instr) = .empty,
    constants: std.ArrayList(u64) = .empty,
    handlers: std.ArrayList(bytecode.Handler) = .empty,
    finally_stack: std.ArrayList([]const tir.Stmt) = .empty,
    marks: std.ArrayList(bytecode.Mark) = .empty,
    at: u32 = 0,
    next_reg: Reg,
    max_reg: Reg,

    fn arena(b: *const Builder) Allocator {
        return b.l.arena;
    }

    fn emit(b: *Builder, instr: Instr) Allocator.Error!void {
        if (b.at != 0 and (b.marks.items.len == 0 or b.marks.items[b.marks.items.len - 1].offset != b.at)) {
            try b.marks.append(b.arena(), .{ .pc = b.pc(), .offset = b.at });
        }
        try b.code.append(b.arena(), instr);
    }

    fn pc(b: *const Builder) u32 {
        return @intCast(b.code.items.len);
    }

    fn emitJump(b: *Builder, op: Op, condition: Reg) Allocator.Error!u32 {
        const at = b.pc();
        try b.emit(.{ .op = op, .a = condition });
        return at;
    }

    fn patch(b: *Builder, at: u32, target: u32) void {
        const instr = b.code.items[at];
        b.code.items[at] = Instr.withWide(instr.op, instr.a, target);
    }

    fn patchAll(b: *Builder, sites: []const u32, target: u32) void {
        for (sites) |site| b.patch(site, target);
    }

    fn temp(b: *Builder) Reg {
        return b.temps(1);
    }

    fn temps(b: *Builder, count: usize) Reg {
        const first = b.next_reg;
        b.next_reg += @intCast(count);
        b.max_reg = @max(b.max_reg, b.next_reg);
        return first;
    }

    fn isLocalReg(b: *const Builder, reg: Reg) bool {
        return reg < b.locals.len;
    }

    fn constantIndex(b: *Builder, bits: u64) Allocator.Error!u16 {
        for (b.constants.items, 0..) |existing, index| {
            if (existing == bits) return @intCast(index);
        }
        try b.constants.append(b.arena(), bits);
        return @intCast(b.constants.items.len - 1);
    }

    fn loadInt(b: *Builder, dest: Reg, value: i32) Allocator.Error!void {
        try b.emit(.{ .op = .load_const, .a = dest, .b = try b.constantIndex(@bitCast(@as(i64, value))) });
    }

    fn ensureInit(b: *Builder, class: tir.ClassId) Allocator.Error!void {
        if (b.isAncestorOfOwner(class) or !b.needsInit(class)) return;
        try b.emit(.{ .op = .init_class, .b = @intCast(class) });
    }

    fn isAncestorOfOwner(b: *const Builder, class: tir.ClassId) bool {
        var current: ?tir.ClassId = b.owner;
        while (current) |id| : (current = b.l.superclassOf(id)) {
            if (id == class) return true;
        }
        return false;
    }

    fn needsInit(b: *const Builder, class: tir.ClassId) bool {
        var current: ?tir.ClassId = class;
        while (current) |id| : (current = b.l.superclassOf(id)) {
            if (b.l.staticInitOf(id) != null) return true;
            if (id >= b.l.prefix_classes) if (b.l.program.classes[id].origin) |origin| if (b.needsInit(origin)) return true;
        }
        return false;
    }

    fn lowerStatements(b: *Builder, statements: []const tir.Stmt) Allocator.Error!void {
        for (statements) |statement| try b.lowerStmt(statement);
    }

    fn lowerStmt(b: *Builder, statement: tir.Stmt) Allocator.Error!void {
        const mark = b.next_reg;
        defer b.next_reg = mark;
        switch (statement) {
            .expr => |value| try b.lowerDiscarded(value),
            .local => |init| if (init.value) |value| {
                _ = try b.lowerExpr(value, @intCast(init.local));
            },
            .block => |statements| try b.lowerStatements(statements),
            .@"if" => |branch| {
                const condition = try b.lowerExpr(branch.condition, null);
                const skip_then = try b.emitJump(.jump_if_not, condition);
                b.next_reg = mark;
                try b.lowerStmt(branch.then.*);
                if (branch.otherwise) |otherwise| {
                    const skip_else = try b.emitJump(.jump, 0);
                    b.patch(skip_then, b.pc());
                    try b.lowerStmt(otherwise.*);
                    b.patch(skip_else, b.pc());
                } else b.patch(skip_then, b.pc());
            },
            .loop => |loop| try b.lowerLoop(loop),
            .labeled => |labeled| {
                b.targets[labeled.target].finally_depth = b.finally_stack.items.len;
                try b.lowerStmt(labeled.body.*);
                b.patchAll(b.targets[labeled.target].breaks.items, b.pc());
            },
            .@"break" => |target| try b.jumpOut(target, .breaks),
            .@"continue" => |target| try b.jumpOut(target, .continues),
            .yield => |yielded| {
                const result = b.targets[yielded.target].result.?;
                _ = try b.lowerExpr(yielded.value, result);
                try b.jumpOut(yielded.target, .breaks);
            },
            .@"return" => |value| {
                if (value) |returned| {
                    const result = try b.lowerExpr(returned, if (b.finally_stack.items.len > 0) b.temp() else null);
                    try b.inlineFinally(0);
                    try b.emit(.{ .op = .ret, .a = result });
                } else {
                    try b.inlineFinally(0);
                    try b.emit(.{ .op = .ret_void });
                }
            },
            .throw => |value| {
                const thrown = try b.lowerExpr(value, null);
                const parent = b.at;
                defer b.at = parent;
                b.at = positionOf(value) orelse parent;
                try b.emit(.{ .op = .throw, .a = thrown });
            },
            .@"try" => |try_statement| try b.lowerTry(try_statement),
            .@"switch" => |switch_statement| try b.lowerSwitch(&switch_statement),
        }
    }

    fn jumpOut(b: *Builder, target: tir.TargetId, comptime list: enum { breaks, continues }) Allocator.Error!void {
        try b.inlineFinally(b.targets[target].finally_depth);
        const site = try b.emitJump(.jump, 0);
        switch (list) {
            .breaks => try b.targets[target].breaks.append(b.arena(), site),
            .continues => try b.targets[target].continues.append(b.arena(), site),
        }
    }

    fn inlineFinally(b: *Builder, down_to: usize) Allocator.Error!void {
        if (b.finally_stack.items.len <= down_to) return;
        const saved = try b.arena().dupe([]const tir.Stmt, b.finally_stack.items);
        var index = saved.len;
        while (index > down_to) {
            index -= 1;
            b.finally_stack.shrinkRetainingCapacity(index);
            try b.lowerStatements(saved[index]);
        }
        b.finally_stack.clearRetainingCapacity();
        try b.finally_stack.appendSlice(b.arena(), saved);
    }

    fn lowerLoop(b: *Builder, loop: tir.Loop) Allocator.Error!void {
        b.targets[loop.target].finally_depth = b.finally_stack.items.len;
        for (loop.init) |init| try b.lowerStmt(init);
        const to_condition: ?u32 = if (loop.test_first) try b.emitJump(.jump, 0) else null;
        const body_start = b.pc();
        try b.lowerStmt(loop.body.*);
        const continue_at = b.pc();
        for (loop.update) |update| {
            const mark = b.next_reg;
            try b.lowerDiscarded(update);
            b.next_reg = mark;
        }
        if (to_condition) |site| b.patch(site, b.pc());
        if (loop.condition) |condition| {
            const mark = b.next_reg;
            const result = try b.lowerExpr(condition, null);
            b.next_reg = mark;
            b.patch(try b.emitJump(.jump_if, result), body_start);
        } else b.patch(try b.emitJump(.jump, 0), body_start);
        const target = b.targets[loop.target];
        b.patchAll(target.continues.items, continue_at);
        b.patchAll(target.breaks.items, b.pc());
    }

    fn lowerTry(b: *Builder, try_statement: tir.Try) Allocator.Error!void {
        const exception = b.temp();
        var exits: std.ArrayList(u32) = .empty;
        var catch_all_ranges: std.ArrayList([2]u32) = .empty;
        if (try_statement.finally) |finally| try b.finally_stack.append(b.arena(), finally);
        const start = b.pc();
        try b.lowerStatements(try_statement.body);
        const end = b.pc();
        try catch_all_ranges.append(b.arena(), .{ start, end });
        if (try_statement.finally != null) _ = b.finally_stack.pop();
        if (try_statement.finally) |finally| try b.lowerStatements(finally);
        try exits.append(b.arena(), try b.emitJump(.jump, 0));

        var catch_handlers: std.ArrayList(bytecode.Handler) = .empty;
        for (try_statement.catches) |catch_clause| {
            const handler_start = b.pc();
            for (catch_clause.types) |caught| {
                try catch_handlers.append(b.arena(), .{
                    .start = start,
                    .end = end,
                    .target = handler_start,
                    .class = try b.l.runtimeClass(caught),
                    .register = @intCast(catch_clause.local),
                });
            }
            if (try_statement.finally) |finally| try b.finally_stack.append(b.arena(), finally);
            try b.lowerStatements(catch_clause.body);
            if (try_statement.finally != null) _ = b.finally_stack.pop();
            try catch_all_ranges.append(b.arena(), .{ handler_start, b.pc() });
            if (try_statement.finally) |finally| try b.lowerStatements(finally);
            try exits.append(b.arena(), try b.emitJump(.jump, 0));
        }
        try b.handlers.appendSlice(b.arena(), catch_handlers.items);

        if (try_statement.finally) |finally| {
            const handler_start = b.pc();
            for (catch_all_ranges.items) |range| {
                if (range[0] == range[1]) continue;
                try b.handlers.append(b.arena(), .{ .start = range[0], .end = range[1], .target = handler_start, .class = null, .register = exception });
            }
            try b.lowerStatements(finally);
            try b.emit(.{ .op = .throw, .a = exception });
        }
        b.patchAll(exits.items, b.pc());
    }

    fn lowerSwitch(b: *Builder, switch_statement: *const tir.Switch) Allocator.Error!void {
        const target = &b.targets[switch_statement.target];
        target.finally_depth = b.finally_stack.items.len;
        if (switch_statement.result) |result| target.result = @intCast(result);
        const mark = b.next_reg;
        const selector = try b.lowerExpr(switch_statement.selector, b.temp());
        const has_null_case = for (switch_statement.cases) |case| {
            const found = for (case.labels) |label| {
                if (label == .null) break true;
            } else false;
            if (found) break true;
        } else false;
        if (switch_statement.kind != .integral and !has_null_case) try b.emit(.{ .op = .null_check, .a = selector });
        if (switch_statement.subject) |subject| try b.emit(.{ .op = .mov, .a = @intCast(subject), .b = selector });

        const body_sites = try b.arena().alloc(std.ArrayList(u32), switch_statement.cases.len);
        for (body_sites) |*sites| sites.* = .empty;
        var default_case: ?usize = null;
        var next_case: std.ArrayList(u32) = .empty;
        for (switch_statement.cases, 0..) |case, index| {
            b.patchAll(next_case.items, b.pc());
            next_case.clearRetainingCapacity();
            var matched: std.ArrayList(u32) = .empty;
            for (case.labels) |label| {
                const scratch = b.next_reg;
                defer b.next_reg = scratch;
                switch (label) {
                    .default => default_case = index,
                    .null => {
                        const test_reg = b.temp();
                        try b.emit(.{ .op = .load_null, .a = test_reg });
                        try b.emit(.{ .op = .eq_ref, .a = test_reg, .b = selector, .c = test_reg });
                        try matched.append(b.arena(), try b.emitJump(.jump_if, test_reg));
                    },
                    .int => |value| {
                        const test_reg = b.temp();
                        try b.loadInt(test_reg, value);
                        try b.emit(.{ .op = .eq_i32, .a = test_reg, .b = selector, .c = test_reg });
                        try matched.append(b.arena(), try b.emitJump(.jump_if, test_reg));
                    },
                    .string => |units| {
                        const arguments = b.temps(2);
                        try b.emit(.{ .op = .mov, .a = arguments, .b = selector });
                        try b.emit(Instr.withWide(.load_string, arguments + 1, try b.l.strings.intern(units)));
                        try b.emit(.{ .op = .call, .a = arguments, .b = @intCast(b.l.methodNamed(types.string_id, "equals")), .c = arguments });
                        try matched.append(b.arena(), try b.emitJump(.jump_if, arguments));
                    },
                    .constant => |value| {
                        const test_reg = try b.lowerExpr(value, b.temp());
                        try b.emit(.{ .op = .eq_ref, .a = test_reg, .b = selector, .c = test_reg });
                        try matched.append(b.arena(), try b.emitJump(.jump_if, test_reg));
                    },
                    .matches => |test_expr| {
                        const test_reg = try b.lowerExpr(test_expr, b.temp());
                        try matched.append(b.arena(), try b.emitJump(.jump_if, test_reg));
                    },
                    .type_test => |type_test| {
                        const test_reg = b.temp();
                        try b.emit(.{ .op = .instanceof, .a = test_reg, .b = @intCast(try b.l.runtimeClass(type_test.type)), .c = selector });
                        const skip = try b.emitJump(.jump_if_not, test_reg);
                        if (type_test.binding) |binding| try b.emit(.{ .op = .mov, .a = @intCast(binding), .b = selector });
                        try matched.append(b.arena(), try b.emitJump(.jump, 0));
                        b.patch(skip, b.pc());
                    },
                }
            }
            try next_case.append(b.arena(), try b.emitJump(.jump, 0));
            b.patchAll(matched.items, b.pc());
            if (case.guard) |guard| {
                const scratch = b.next_reg;
                const passed = try b.lowerExpr(guard, null);
                b.next_reg = scratch;
                try next_case.append(b.arena(), try b.emitJump(.jump_if_not, passed));
            }
            try body_sites[index].append(b.arena(), try b.emitJump(.jump, 0));
        }
        b.patchAll(next_case.items, b.pc());
        if (default_case) |index| {
            try body_sites[index].append(b.arena(), try b.emitJump(.jump, 0));
        } else {
            try target.breaks.append(b.arena(), try b.emitJump(.jump, 0));
        }
        b.next_reg = mark + 1;
        for (switch_statement.cases, 0..) |case, index| {
            b.patchAll(body_sites[index].items, b.pc());
            try b.lowerStatements(case.body);
            if (case.arrow) try b.targets[switch_statement.target].breaks.append(b.arena(), try b.emitJump(.jump, 0));
        }
        b.patchAll(b.targets[switch_statement.target].breaks.items, b.pc());
        b.next_reg = mark;
    }

    fn lowerDiscarded(b: *Builder, value: *const tir.Expr) Allocator.Error!void {
        if (value.kind == .increment and !value.kind.increment.prefix) {
            var prefixed = value.kind.increment;
            prefixed.prefix = true;
            _ = try b.lowerIncrement(value.type, prefixed, null);
        } else _ = try b.lowerExpr(value, null);
    }

    fn into(b: *Builder, want: ?Reg) Reg {
        return want orelse b.temp();
    }

    fn moveTo(b: *Builder, source: Reg, want: ?Reg) Allocator.Error!Reg {
        const dest = want orelse return source;
        if (dest != source) try b.emit(.{ .op = .mov, .a = dest, .b = source });
        return dest;
    }

    fn lowerExpr(b: *Builder, value: *const tir.Expr, want: ?Reg) Allocator.Error!Reg {
        const parent = b.at;
        defer b.at = parent;
        b.at = positionOf(value) orelse parent;
        switch (value.kind) {
            .constant => |constant| return b.lowerConstant(constant, b.into(want)),
            .local => |id| return b.moveTo(@intCast(id), want),
            .static_field => |id| {
                const dest = b.into(want);
                try b.ensureInit(b.l.program.fields[id].owner);
                try b.emit(.{ .op = .get_static, .a = dest, .b = @intCast(id) });
                return dest;
            },
            .field => |access| {
                const dest = b.into(want);
                const mark = b.next_reg;
                const object = try b.lowerExpr(access.object, null);
                try b.emitFieldLoad(dest, object, access.field);
                b.next_reg = mark;
                return dest;
            },
            .index => |index| {
                const dest = b.into(want);
                const mark = b.next_reg;
                var array = try b.lowerExpr(index.array, null);
                if (b.isLocalReg(array) and writesLocals(index.index)) array = try b.moveTo(array, b.temp());
                const position = try b.lowerExpr(index.index, null);
                try b.emit(.{ .op = arrayLoadOp(elementKind(value.type)), .a = dest, .b = array, .c = position });
                b.next_reg = mark;
                return dest;
            },
            .array_length => |array| {
                const dest = b.into(want);
                const mark = b.next_reg;
                const source = try b.lowerExpr(array, null);
                try b.emit(.{ .op = .array_length, .a = dest, .b = source });
                b.next_reg = mark;
                return dest;
            },
            .convert => |operand| {
                const dest = b.into(want);
                const mark = b.next_reg;
                const source = try b.lowerExpr(operand, null);
                try b.emitConvert(operand.type, value.type, source, dest);
                b.next_reg = mark;
                return dest;
            },
            .unary => |unary| {
                const dest = b.into(want);
                const mark = b.next_reg;
                const operand = try b.lowerExpr(unary.operand, null);
                const op: Op = switch (unary.op) {
                    .not => .not_bool,
                    .negate => switch (reprOf(value.type)) {
                        .i32 => .neg_i32,
                        .i64 => .neg_i64,
                        .f32 => .neg_f32,
                        .f64 => .neg_f64,
                        .ref => unreachable,
                    },
                    .complement => if (value.type == .long) .not_i64 else .not_i32,
                };
                try b.emit(.{ .op = op, .a = dest, .b = operand });
                b.next_reg = mark;
                return dest;
            },
            .binary => |binary| {
                const dest = b.into(want);
                const mark = b.next_reg;
                var lhs = try b.lowerExpr(binary.lhs, null);
                if (b.isLocalReg(lhs) and writesLocals(binary.rhs)) lhs = try b.moveTo(lhs, b.temp());
                const rhs = try b.lowerExpr(binary.rhs, null);
                try b.emit(.{ .op = binaryOpcode(binary.op, reprOf(binary.operand_type)), .a = dest, .b = lhs, .c = rhs });
                b.next_reg = mark;
                return dest;
            },
            .baked => |baked| {
                const dest = b.into(want);
                for (baked.nodes) |node| if (node == .static) try b.ensureInit(b.l.program.fields[node.static].owner);
                try b.emit(Instr.withWide(.load_baked, dest, try b.l.bakedValue(baked)));
                return dest;
            },
            .bind => |bind| {
                const dest = b.into(want);
                try b.lowerBind(bind);
                try b.loadInt(dest, 1);
                return dest;
            },
            .logical => |logical| {
                const dest = b.into(want);
                const mark = b.next_reg;
                if (logical.op == .@"and" and logical.lhs.kind == .bind) {
                    try b.lowerBind(logical.lhs.kind.bind);
                    return b.lowerExpr(logical.rhs, dest);
                }
                _ = try b.lowerExpr(logical.lhs, dest);
                const skip = try b.emitJump(if (logical.op == .@"and") .jump_if_not else .jump_if, dest);
                _ = try b.lowerExpr(logical.rhs, dest);
                b.patch(skip, b.pc());
                b.next_reg = mark;
                return dest;
            },
            .conditional => |conditional| {
                const dest = b.into(want);
                const mark = b.next_reg;
                const condition = try b.lowerExpr(conditional.condition, null);
                const to_else = try b.emitJump(.jump_if_not, condition);
                b.next_reg = mark;
                _ = try b.lowerExpr(conditional.then, dest);
                const to_end = try b.emitJump(.jump, 0);
                b.patch(to_else, b.pc());
                _ = try b.lowerExpr(conditional.otherwise, dest);
                b.patch(to_end, b.pc());
                b.next_reg = mark;
                return dest;
            },
            .concat => |parts| {
                const dest = b.into(want);
                const mark = b.next_reg;
                try b.lowerToString(parts[0], dest);
                for (parts[1..]) |part| {
                    const piece = b.temp();
                    try b.lowerToString(part, piece);
                    try b.emit(.{ .op = .concat, .a = dest, .b = dest, .c = piece });
                    b.next_reg = mark;
                }
                return dest;
            },
            .assign => |assign| return b.lowerAssign(value.type, assign, want),
            .compound_assign => |compound| return b.lowerCompound(value.type, compound, want),
            .increment => |increment| return b.lowerIncrement(value.type, increment, want),
            .call => |invocation| return b.lowerCall(invocation, want),
            .new_object => |new| {
                const dest = b.into(want);
                const mark = b.next_reg;
                try b.ensureInit(new.class);
                if (new.runtime) |runtime| {
                    if (runtime == .fixed) {
                        try b.emit(.{ .op = .new_object, .a = dest, .b = @intCast(try b.l.runtimeClass(runtime.fixed)) });
                    } else {
                        const class = try b.lowerRuntimeType(runtime, null);
                        try b.emit(.{ .op = .new_object_dyn, .a = dest, .b = class });
                    }
                } else try b.emit(.{ .op = .new_object, .a = dest, .b = @intCast(new.class) });
                const first = b.temps(1 + new.arguments.len);
                try b.emit(.{ .op = .mov, .a = first, .b = dest });
                for (new.arguments, 0..) |argument, index| _ = try b.lowerExpr(argument, @intCast(first + 1 + index));
                try b.emit(.{ .op = .call, .a = first, .b = @intCast(new.constructor), .c = first });
                b.next_reg = mark;
                return dest;
            },
            .new_array => |new| {
                const dest = b.into(want);
                const mark = b.next_reg;
                if (new.element) |element| if (element != .fixed) {
                    const element_class = try b.lowerRuntimeType(element, null);
                    const array_class = b.temp();
                    try b.emit(.{ .op = .array_class, .a = array_class, .b = element_class });
                    const length = try b.lowerExpr(new.lengths[0], null);
                    try b.emit(.{ .op = .new_array_dyn, .a = dest, .b = array_class, .c = length });
                    b.next_reg = mark;
                    return dest;
                };
                const class = try b.l.runtimeClass(value.type);
                const first = b.temps(new.lengths.len);
                for (new.lengths, 0..) |length, index| _ = try b.lowerExpr(length, @intCast(first + index));
                if (new.lengths.len == 1) {
                    try b.emit(.{ .op = .new_array, .a = dest, .b = @intCast(class), .c = first });
                } else {
                    try b.emit(.{ .op = .new_multi_array, .a = dest, .b = @intCast(class), .c = first });
                    try b.emit(.{ .op = .data, .a = @intCast(new.lengths.len) });
                }
                b.next_reg = mark;
                return dest;
            },
            .array_literal => |elements| {
                const dest = b.into(want);
                const mark = b.next_reg;
                const length = b.temp();
                try b.loadInt(length, @intCast(elements.len));
                try b.emit(.{ .op = .new_array, .a = dest, .b = @intCast(try b.l.runtimeClass(value.type)), .c = length });
                const store = arrayStoreOp(elementKind(value.type.array.*));
                for (elements, 0..) |element, index| {
                    const scratch = b.next_reg;
                    const element_reg = try b.lowerExpr(element, null);
                    const position = b.temp();
                    try b.loadInt(position, @intCast(index));
                    try b.emit(.{ .op = store, .a = element_reg, .b = dest, .c = position });
                    b.next_reg = scratch;
                }
                b.next_reg = mark;
                return dest;
            },
            .instanceof => |test_expr| {
                const dest = b.into(want);
                const mark = b.next_reg;
                const operand = try b.lowerExpr(test_expr.operand, null);
                if (test_expr.runtime) |runtime| {
                    const class = try b.lowerRuntimeType(runtime, null);
                    try b.emit(.{ .op = .instanceof_dyn, .a = dest, .b = class, .c = operand });
                } else try b.emit(.{ .op = .instanceof, .a = dest, .b = @intCast(try b.l.runtimeClass(test_expr.target)), .c = operand });
                if (test_expr.binding) |binding| try b.emit(.{ .op = .mov, .a = @intCast(binding), .b = operand });
                b.next_reg = mark;
                return dest;
            },
            .cast => |operand| {
                const dest = b.into(want);
                const mark = b.next_reg;
                const source = try b.lowerExpr(operand, null);
                try b.emit(.{ .op = .checkcast, .a = dest, .b = @intCast(try b.l.runtimeClass(value.type)), .c = source });
                b.next_reg = mark;
                return dest;
            },
            .cast_runtime => |cast| {
                const dest = b.into(want);
                const mark = b.next_reg;
                const source = try b.lowerExpr(cast.operand, null);
                const class = try b.lowerRuntimeType(cast.target, null);
                try b.emit(.{ .op = .checkcast_dyn, .a = dest, .b = class, .c = source });
                b.next_reg = mark;
                return dest;
            },
            .type_arg => |type_arg| {
                const dest = b.into(want);
                const mark = b.next_reg;
                const object = try b.lowerExpr(type_arg.object, null);
                try b.emit(.{ .op = .type_arg, .a = dest, .b = object, .c = @intCast(try b.l.variableIndex(type_arg.variable)) });
                b.next_reg = mark;
                return dest;
            },
            .class_literal => |runtime| {
                const dest = b.into(want);
                const mark = b.next_reg;
                const class = try b.lowerRuntimeType(runtime, null);
                try b.emit(.{ .op = .class_object, .a = dest, .b = class });
                b.next_reg = mark;
                return dest;
            },
            .switch_value => |switch_value| {
                try b.lowerSwitch(switch_value);
                return b.moveTo(@intCast(switch_value.result.?), want);
            },
        }
    }

    fn lowerBind(b: *Builder, bind: tir.Bind) Allocator.Error!void {
        const mark = b.next_reg;
        _ = try b.lowerExpr(bind.value, @intCast(bind.local));
        b.next_reg = mark;
    }

    fn lowerConstant(b: *Builder, constant: tir.Constant, dest: Reg) Allocator.Error!Reg {
        const bits: u64 = switch (constant) {
            .string => |units| {
                try b.emit(Instr.withWide(.load_string, dest, try b.l.strings.intern(units)));
                return dest;
            },
            .null => {
                try b.emit(.{ .op = .load_null, .a = dest });
                return dest;
            },
            .boolean => |v| @intFromBool(v),
            .char => |v| v,
            .int => |v| @bitCast(@as(i64, v)),
            .long => |v| @bitCast(v),
            .float => |v| @as(u32, @bitCast(v)),
            .double => |v| @bitCast(v),
        };
        try b.emit(.{ .op = .load_const, .a = dest, .b = try b.constantIndex(bits) });
        return dest;
    }

    fn emitFieldLoad(b: *Builder, dest: Reg, object: Reg, field_id: tir.FieldId) Allocator.Error!void {
        const op: Op = switch (elementKind(b.l.program.fields[field_id].type)) {
            .byte => .get_field_i8,
            .boolean => .get_field_u8,
            .short => .get_field_i16,
            .char => .get_field_u16,
            .int => .get_field_i32,
            .float, .ref => .get_field_u32,
            .long, .double => .get_field_u64,
        };
        try b.emit(.{ .op = op, .a = dest, .b = object, .c = @intCast(b.l.field_offsets[field_id]) });
    }

    fn emitFieldStore(b: *Builder, value: Reg, object: Reg, field_id: tir.FieldId) Allocator.Error!void {
        const op: Op = switch (elementKind(b.l.program.fields[field_id].type).size()) {
            1 => .put_field_8,
            2 => .put_field_16,
            4 => .put_field_32,
            else => .put_field_64,
        };
        try b.emit(.{ .op = op, .a = value, .b = object, .c = @intCast(b.l.field_offsets[field_id]) });
    }

    fn emitConvert(b: *Builder, from: Type, to: Type, source: Reg, dest: Reg) Allocator.Error!void {
        const from_repr = reprOf(from);
        const narrow: ?Op = switch (to) {
            .byte => .i2b,
            .short => .i2s,
            .char => .i2c,
            else => null,
        };
        if (narrow) |narrow_op| {
            const as_int: Reg = switch (from_repr) {
                .i32 => source,
                else => blk: {
                    try b.emitConvert(from, .int, source, dest);
                    break :blk dest;
                },
            };
            try b.emit(.{ .op = narrow_op, .a = dest, .b = as_int });
            return;
        }
        const op: ?Op = switch (to) {
            .int => switch (from_repr) {
                .i32 => null,
                .i64 => .l2i,
                .f32 => .f2i,
                .f64 => .d2i,
                .ref => unreachable,
            },
            .long => switch (from_repr) {
                .i32 => .i2l,
                .i64 => null,
                .f32 => .f2l,
                .f64 => .d2l,
                .ref => unreachable,
            },
            .float => switch (from_repr) {
                .i32 => .i2f,
                .i64 => .l2f,
                .f32 => null,
                .f64 => .d2f,
                .ref => unreachable,
            },
            .double => switch (from_repr) {
                .i32 => .i2d,
                .i64 => .l2d,
                .f32 => .f2d,
                .f64 => null,
                .ref => unreachable,
            },
            else => null,
        };
        if (op) |convert_op| {
            try b.emit(.{ .op = convert_op, .a = dest, .b = source });
        } else if (dest != source) {
            try b.emit(.{ .op = .mov, .a = dest, .b = source });
        }
    }

    fn lowerToString(b: *Builder, value: *const tir.Expr, dest: Reg) Allocator.Error!void {
        const mark = b.next_reg;
        defer b.next_reg = mark;
        const source = try b.lowerExpr(value, null);
        try b.emitToString(value.type, source, dest);
    }

    fn emitToString(b: *Builder, source_type: Type, source: Reg, dest: Reg) Allocator.Error!void {
        const op: Op = switch (source_type) {
            .boolean => .str_bool,
            .char => .str_char,
            .byte, .short, .int => .str_i32,
            .long => .str_i64,
            .float => .str_f32,
            .double => .str_f64,
            .class => |class_type| if (class_type.id == types.string_id) .str_ref else return b.emitObjectToString(source, dest),
            .array, .type_var, .wildcard => return b.emitObjectToString(source, dest),
            else => .str_ref,
        };
        try b.emit(.{ .op = op, .a = dest, .b = source });
    }

    fn emitObjectToString(b: *Builder, source: Reg, dest: Reg) Allocator.Error!void {
        const mark = b.next_reg;
        defer b.next_reg = mark;
        const receiver = b.temp();
        try b.emit(.{ .op = .mov, .a = receiver, .b = source });
        const is_null = try b.emitJump(.jump_if_null, receiver);
        const to_string = b.l.methodNamed(types.object_id, "toString");
        try b.emit(.{ .op = .call_virtual, .a = dest, .b = @intCast(b.l.method_slots[to_string].?), .c = receiver });
        const done = try b.emitJump(.jump, 0);
        b.patch(is_null, b.pc());
        try b.emit(.{ .op = .str_ref, .a = dest, .b = receiver });
        b.patch(done, b.pc());
    }

    fn resolvePlace(b: *Builder, target: tir.Target) Allocator.Error!Place {
        return switch (target) {
            .local => |id| .{ .local = @intCast(id) },
            .static_field => |id| blk: {
                try b.ensureInit(b.l.program.fields[id].owner);
                break :blk .{ .static_field = id };
            },
            .field => |access| .{ .field = .{ .object = try b.lowerExpr(access.object, b.temp()), .field = access.field } },
            .index => |index| blk: {
                const array = try b.lowerExpr(index.array, b.temp());
                break :blk .{ .index = .{ .array = array, .index = try b.lowerExpr(index.index, b.temp()) } };
            },
        };
    }

    fn loadPlace(b: *Builder, place: Place, place_type: Type, dest: Reg) Allocator.Error!void {
        switch (place) {
            .local => |reg| if (reg != dest) try b.emit(.{ .op = .mov, .a = dest, .b = reg }),
            .static_field => |id| try b.emit(.{ .op = .get_static, .a = dest, .b = @intCast(id) }),
            .field => |access| try b.emitFieldLoad(dest, access.object, access.field),
            .index => |index| try b.emit(.{ .op = arrayLoadOp(elementKind(place_type)), .a = dest, .b = index.array, .c = index.index }),
        }
    }

    fn storePlace(b: *Builder, place: Place, place_type: Type, source: Reg) Allocator.Error!void {
        switch (place) {
            .local => |reg| if (reg != source) try b.emit(.{ .op = .mov, .a = reg, .b = source }),
            .static_field => |id| try b.emit(.{ .op = .put_static, .a = source, .b = @intCast(id) }),
            .field => |access| try b.emitFieldStore(source, access.object, access.field),
            .index => |index| try b.emit(.{ .op = arrayStoreOp(elementKind(place_type)), .a = source, .b = index.array, .c = index.index }),
        }
    }

    fn lowerAssign(b: *Builder, result_type: Type, assign: tir.Assign, want: ?Reg) Allocator.Error!Reg {
        if (assign.target == .local) {
            const reg: Reg = @intCast(assign.target.local);
            if (readsLocal(assign.value, assign.target.local)) {
                const mark = b.next_reg;
                const staged = try b.lowerExpr(assign.value, b.temp());
                try b.emit(.{ .op = .mov, .a = reg, .b = staged });
                b.next_reg = mark;
            } else _ = try b.lowerExpr(assign.value, reg);
            return b.moveTo(reg, want);
        }
        const dest = b.into(want);
        const mark = b.next_reg;
        const place = try b.resolvePlace(assign.target);
        _ = try b.lowerExpr(assign.value, dest);
        try b.storePlace(place, result_type, dest);
        b.next_reg = mark;
        return dest;
    }

    fn lowerCompound(b: *Builder, result_type: Type, compound: tir.CompoundAssign, want: ?Reg) Allocator.Error!Reg {
        if (compound.target == .local and !compound.concat and compound.boxing == null and
            result_type.eql(compound.operation_type) and !writesLocals(compound.value))
        {
            const local: Reg = @intCast(compound.target.local);
            const mark = b.next_reg;
            const operand = try b.lowerExpr(compound.value, null);
            try b.emit(.{ .op = binaryOpcode(compound.op, reprOf(compound.operation_type)), .a = local, .b = local, .c = operand });
            b.next_reg = mark;
            return b.moveTo(local, want);
        }
        const dest = b.into(want);
        const mark = b.next_reg;
        const place = try b.resolvePlace(compound.target);
        const old = b.temp();
        try b.loadPlace(place, result_type, old);
        if (compound.concat) {
            const piece = b.temp();
            try b.lowerToString(compound.value, piece);
            try b.emit(.{ .op = .str_ref, .a = old, .b = old });
            try b.emit(.{ .op = .concat, .a = dest, .b = old, .c = piece });
        } else {
            const stored_type = if (compound.boxing) |boxing| boxing.primitive else result_type;
            if (compound.boxing) |boxing| try b.emitDirectCall(boxing.unbox, old, old);
            const widened = b.temp();
            try b.emitConvert(stored_type, compound.operation_type, old, widened);
            const operand = try b.lowerExpr(compound.value, null);
            try b.emit(.{ .op = binaryOpcode(compound.op, reprOf(compound.operation_type)), .a = widened, .b = widened, .c = operand });
            try b.emitConvert(compound.operation_type, stored_type, widened, dest);
            if (compound.boxing) |boxing| try b.emitDirectCall(boxing.box, dest, dest);
        }
        try b.storePlace(place, result_type, dest);
        b.next_reg = mark;
        return dest;
    }

    fn emitDirectCall(b: *Builder, method_id: tir.MethodId, argument: Reg, dest: Reg) Allocator.Error!void {
        const method = b.l.program.methods[method_id];
        if (method.kind == .static) try b.ensureInit(method.owner);
        const first = b.temp();
        try b.emit(.{ .op = .mov, .a = first, .b = argument });
        try b.emit(.{ .op = .call, .a = dest, .b = @intCast(method_id), .c = first });
    }

    fn lowerIncrement(b: *Builder, result_type: Type, increment: tir.Increment, want: ?Reg) Allocator.Error!Reg {
        if (increment.target == .local and increment.boxing == null and result_type.eql(result_type.unaryPromoted())) {
            const local: Reg = @intCast(increment.target.local);
            const dest = if (increment.prefix) local else b.into(want);
            if (!increment.prefix) try b.emit(.{ .op = .mov, .a = dest, .b = local });
            const mark = b.next_reg;
            const one = b.temp();
            try b.emit(.{ .op = .load_const, .a = one, .b = try b.constantIndex(incrementBits(result_type, increment.delta)) });
            try b.emit(.{ .op = binaryOpcode(.add, reprOf(result_type)), .a = local, .b = local, .c = one });
            b.next_reg = mark;
            return b.moveTo(dest, want);
        }
        const dest = b.into(want);
        const mark = b.next_reg;
        const place = try b.resolvePlace(increment.target);
        const current = b.temp();
        try b.loadPlace(place, result_type, current);
        if (!increment.prefix) try b.emit(.{ .op = .mov, .a = dest, .b = current });
        const stored_type = if (increment.boxing) |boxing| boxing.primitive else result_type;
        if (increment.boxing) |boxing| try b.emitDirectCall(boxing.unbox, current, current);
        const operation_type = stored_type.unaryPromoted();
        const widened = b.temp();
        try b.emitConvert(stored_type, operation_type, current, widened);
        const one = b.temp();
        try b.emit(.{ .op = .load_const, .a = one, .b = try b.constantIndex(incrementBits(operation_type, increment.delta)) });
        try b.emit(.{ .op = binaryOpcode(.add, reprOf(operation_type)), .a = widened, .b = widened, .c = one });
        try b.emitConvert(operation_type, stored_type, widened, current);
        if (increment.boxing) |boxing| try b.emitDirectCall(boxing.box, current, current);
        try b.storePlace(place, result_type, current);
        if (increment.prefix) try b.emit(.{ .op = .mov, .a = dest, .b = current });
        b.next_reg = mark;
        return dest;
    }

    fn lowerRuntimeType(b: *Builder, runtime: tir.RuntimeType, want: ?Reg) Allocator.Error!Reg {
        switch (runtime) {
            .fixed => |t| {
                const dest = b.into(want);
                try b.loadInt(dest, @intCast(try b.l.runtimeClass(t)));
                return dest;
            },
            .dynamic => |value| return b.lowerExpr(value, want),
            .instantiate => |instantiate| {
                const dest = b.into(want);
                const mark = b.next_reg;
                const first = b.temps(instantiate.args.len);
                for (instantiate.args, 0..) |arg, index| _ = try b.lowerRuntimeType(arg, @intCast(first + index));
                try b.emit(.{ .op = .instantiate, .a = dest, .b = @intCast(instantiate.class), .c = first });
                try b.emit(.{ .op = .data, .a = @intCast(instantiate.args.len) });
                b.next_reg = mark;
                return dest;
            },
            .array => |element| {
                const dest = b.into(want);
                const mark = b.next_reg;
                const element_class = try b.lowerRuntimeType(element.*, null);
                try b.emit(.{ .op = .array_class, .a = dest, .b = element_class });
                b.next_reg = mark;
                return dest;
            },
        }
    }

    fn lowerCall(b: *Builder, invocation: tir.Call, want: ?Reg) Allocator.Error!Reg {
        const dest = b.into(want);
        const mark = b.next_reg;
        const receiver_count: usize = if (invocation.receiver != null) 1 else 0;
        const first = b.temps(receiver_count + invocation.arguments.len + invocation.type_arguments.len);
        if (invocation.receiver) |receiver| _ = try b.lowerExpr(receiver, first);
        for (invocation.arguments, 0..) |argument, index| {
            _ = try b.lowerExpr(argument, @intCast(first + receiver_count + index));
        }
        for (invocation.type_arguments, 0..) |runtime, index| {
            _ = try b.lowerRuntimeType(runtime, @intCast(first + receiver_count + invocation.arguments.len + index));
        }
        const method = b.l.program.methods[invocation.method];
        switch (invocation.dispatch) {
            .static => {
                try b.ensureInit(method.owner);
                try b.emit(.{ .op = .call, .a = dest, .b = @intCast(invocation.method), .c = first });
            },
            .special => try b.emit(.{ .op = .call, .a = dest, .b = @intCast(invocation.method), .c = first }),
            .virtual => try b.emit(.{ .op = .call_virtual, .a = dest, .b = @intCast(b.l.method_slots[invocation.method].?), .c = first }),
            .interface => try b.emit(.{ .op = .call_interface, .a = dest, .b = @intCast(invocation.method), .c = first }),
        }
        b.next_reg = mark;
        return dest;
    }
};

fn incrementBits(operation_type: Type, delta: i8) u64 {
    const wide: i64 = delta;
    return switch (operation_type) {
        .int, .long => @bitCast(wide),
        .float => @as(u32, @bitCast(@as(f32, @floatFromInt(wide)))),
        .double => @bitCast(@as(f64, @floatFromInt(wide))),
        else => unreachable,
    };
}

fn positionOf(value: *const tir.Expr) ?u32 {
    if (value.kind == .call) if (value.kind.call.at) |at| return at;
    return if (value.span.end > 0) value.span.start else null;
}

fn arrayLoadOp(kind: ElementKind) Op {
    return switch (kind) {
        .byte => .array_load_i8,
        .boolean => .array_load_u8,
        .short => .array_load_i16,
        .char => .array_load_u16,
        .int => .array_load_i32,
        .float => .array_load_u32,
        .long, .double => .array_load_u64,
        .ref => .array_load_ref,
    };
}

fn arrayStoreOp(kind: ElementKind) Op {
    return switch (kind) {
        .boolean, .byte => .array_store_8,
        .short, .char => .array_store_16,
        .int, .float => .array_store_32,
        .long, .double => .array_store_64,
        .ref => .array_store_ref,
    };
}

fn readsLocal(value: *const tir.Expr, local: tir.LocalId) bool {
    return switch (value.kind) {
        .constant, .static_field, .baked => false,
        .local => |id| id == local,
        .assign => |assign| targetReads(assign.target, local) or readsLocal(assign.value, local),
        .compound_assign => |compound| targetReads(compound.target, local) or readsLocal(compound.value, local),
        .increment => |increment| targetReads(increment.target, local),
        .convert, .array_length, .cast => |operand| readsLocal(operand, local),
        .unary => |unary| readsLocal(unary.operand, local),
        .binary => |binary| readsLocal(binary.lhs, local) or readsLocal(binary.rhs, local),
        .logical => |logical| readsLocal(logical.lhs, local) or readsLocal(logical.rhs, local),
        .conditional => |conditional| readsLocal(conditional.condition, local) or readsLocal(conditional.then, local) or readsLocal(conditional.otherwise, local),
        .field => |access| readsLocal(access.object, local),
        .index => |index| readsLocal(index.array, local) or readsLocal(index.index, local),
        .instanceof, .switch_value, .cast_runtime, .type_arg, .class_literal, .bind => true,
        .concat, .array_literal => |parts| for (parts) |part| {
            if (readsLocal(part, local)) break true;
        } else false,
        .call => |invocation| invocation.type_arguments.len > 0 or for (invocation.arguments) |argument| {
            if (readsLocal(argument, local)) break true;
        } else if (invocation.receiver) |receiver| readsLocal(receiver, local) else false,
        .new_object => |new| isDynamic(new.runtime) or for (new.arguments) |argument| {
            if (readsLocal(argument, local)) break true;
        } else false,
        .new_array => |new| isDynamic(new.element) or for (new.lengths) |length| {
            if (readsLocal(length, local)) break true;
        } else false,
    };
}

fn targetReads(target: tir.Target, local: tir.LocalId) bool {
    return switch (target) {
        .local => |id| id == local,
        .static_field => false,
        .field => |access| readsLocal(access.object, local),
        .index => |index| readsLocal(index.array, local) or readsLocal(index.index, local),
    };
}

fn writesLocals(value: *const tir.Expr) bool {
    return switch (value.kind) {
        .constant, .local, .static_field, .baked => false,
        .assign => |assign| assign.target == .local or writesLocals(assign.value),
        .compound_assign => |compound| compound.target == .local or writesLocals(compound.value),
        .increment => |increment| increment.target == .local,
        .convert, .array_length, .cast => |operand| writesLocals(operand),
        .unary => |unary| writesLocals(unary.operand),
        .binary => |binary| writesLocals(binary.lhs) or writesLocals(binary.rhs),
        .logical => |logical| writesLocals(logical.lhs) or writesLocals(logical.rhs),
        .conditional => |conditional| writesLocals(conditional.condition) or writesLocals(conditional.then) or writesLocals(conditional.otherwise),
        .field => |access| writesLocals(access.object),
        .index => |index| writesLocals(index.array) or writesLocals(index.index),
        .instanceof, .switch_value, .cast_runtime, .type_arg, .class_literal, .bind => true,
        .concat, .array_literal => |parts| for (parts) |part| {
            if (writesLocals(part)) break true;
        } else false,
        .call => |invocation| invocation.type_arguments.len > 0 or for (invocation.arguments) |argument| {
            if (writesLocals(argument)) break true;
        } else false,
        .new_object => |new| isDynamic(new.runtime) or for (new.arguments) |argument| {
            if (writesLocals(argument)) break true;
        } else false,
        .new_array => |new| isDynamic(new.element) or for (new.lengths) |length| {
            if (writesLocals(length)) break true;
        } else false,
    };
}

fn binaryOpcode(op: tir.BinaryOp, repr: Repr) Op {
    return switch (repr) {
        .i32 => switch (op) {
            .add => .add_i32,
            .subtract => .sub_i32,
            .multiply => .mul_i32,
            .divide => .div_i32,
            .remainder => .rem_i32,
            .bit_and => .and_i32,
            .bit_or => .or_i32,
            .bit_xor => .xor_i32,
            .shift_left => .shl_i32,
            .shift_right => .shr_i32,
            .unsigned_shift_right => .ushr_i32,
            .equal => .eq_i32,
            .not_equal => .ne_i32,
            .less => .lt_i32,
            .less_equal => .le_i32,
            .greater => .gt_i32,
            .greater_equal => .ge_i32,
        },
        .i64 => switch (op) {
            .add => .add_i64,
            .subtract => .sub_i64,
            .multiply => .mul_i64,
            .divide => .div_i64,
            .remainder => .rem_i64,
            .bit_and => .and_i64,
            .bit_or => .or_i64,
            .bit_xor => .xor_i64,
            .shift_left => .shl_i64,
            .shift_right => .shr_i64,
            .unsigned_shift_right => .ushr_i64,
            .equal => .eq_i64,
            .not_equal => .ne_i64,
            .less => .lt_i64,
            .less_equal => .le_i64,
            .greater => .gt_i64,
            .greater_equal => .ge_i64,
        },
        .f32 => switch (op) {
            .add => .add_f32,
            .subtract => .sub_f32,
            .multiply => .mul_f32,
            .divide => .div_f32,
            .remainder => .rem_f32,
            .equal => .eq_f32,
            .not_equal => .ne_f32,
            .less => .lt_f32,
            .less_equal => .le_f32,
            .greater => .gt_f32,
            .greater_equal => .ge_f32,
            else => unreachable,
        },
        .f64 => switch (op) {
            .add => .add_f64,
            .subtract => .sub_f64,
            .multiply => .mul_f64,
            .divide => .div_f64,
            .remainder => .rem_f64,
            .equal => .eq_f64,
            .not_equal => .ne_f64,
            .less => .lt_f64,
            .less_equal => .le_f64,
            .greater => .gt_f64,
            .greater_equal => .ge_f64,
            else => unreachable,
        },
        .ref => switch (op) {
            .equal => .eq_ref,
            .not_equal => .ne_ref,
            else => unreachable,
        },
    };
}
