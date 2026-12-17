const std = @import("std");
const builtins = @import("../builtins.zig");
const bytecode = @import("bytecode.zig");
const format = @import("format.zig");
const natives = @import("natives.zig");
const heap_module = @import("heap.zig");

const Allocator = std.mem.Allocator;
const Heap = heap_module.Heap;
const Ref = heap_module.Ref;

pub const Error = error{ JavaThrow, OutOfMemory, WriteFailed };

pub const Exception = struct {
    class_name: []const u8,
    message: ?[]const u8,
};

const ClassState = enum { uninitialized, initializing, initialized };

const Frame = struct {
    function: u32,
    pc: u32,
    base: u32,
    return_to: ?u32,
    initializes: ?u32,
};

const quantum = 10_000;

const native_arity = blk: {
    var table: [@typeInfo(builtins.Native).@"enum".field_names.len]u8 = @splat(0);
    for (builtins.classes) |class| {
        for (class.methods) |method| table[@backingInt(method.native)] = method.params.len + @intFromBool(!method.static);
    }
    break :blk table;
};

pub const Vm = struct {
    gpa: Allocator,
    io: std.Io,
    program: *const bytecode.Program,
    out: *std.Io.Writer,
    heap: Heap,
    statics: []u64,
    class_states: []ClassState,
    string_refs: []Ref,
    registers: std.ArrayList(u64) = .empty,
    frames: std.ArrayList(Frame) = .empty,
    pending: ?Exception = null,
    message_buffer: [256]u8 = undefined,
    budget: u32 = quantum,
    next_hash: u32 = 0x2545F491,

    pub fn init(gpa: Allocator, io: std.Io, program: *const bytecode.Program, out: *std.Io.Writer) Allocator.Error!Vm {
        var heap = try Heap.init(gpa, 1 << 16);
        errdefer heap.deinit();
        const statics = try gpa.alloc(u64, program.static_count);
        @memset(statics, 0);
        const class_states = try gpa.alloc(ClassState, program.classes.len);
        @memset(class_states, .uninitialized);
        const string_refs = try gpa.alloc(Ref, program.strings.len);
        for (program.strings, string_refs) |units, *ref| ref.* = try heap.newString(builtins.string_id, units);
        for (program.builtin_statics) |builtin| {
            statics[builtin.field] = switch (builtin.value) {
                .system_out => try heap.allocate(builtins.print_stream_id, 0),
            };
        }
        return .{
            .gpa = gpa,
            .io = io,
            .program = program,
            .out = out,
            .heap = heap,
            .statics = statics,
            .class_states = class_states,
            .string_refs = string_refs,
        };
    }

    pub fn deinit(vm: *Vm) void {
        vm.heap.deinit();
        vm.gpa.free(vm.statics);
        vm.gpa.free(vm.class_states);
        vm.gpa.free(vm.string_refs);
        vm.registers.deinit(vm.gpa);
        vm.frames.deinit(vm.gpa);
    }

    pub fn throw(vm: *Vm, class_name: []const u8, comptime message_format: []const u8, args: anytype) Error {
        const message = std.fmt.bufPrint(&vm.message_buffer, message_format, args) catch vm.message_buffer[0..];
        vm.pending = .{ .class_name = class_name, .message = message };
        return error.JavaThrow;
    }

    pub fn runMain(vm: *Vm) Error!void {
        const main = vm.program.functions[vm.program.main];
        try vm.pushFrame(vm.program.main, null, null);
        try vm.initClass(main.class);
        try vm.interpret();
    }

    pub fn writeStackTrace(vm: *const Vm, w: *std.Io.Writer) std.Io.Writer.Error!void {
        const exception = vm.pending orelse return;
        try w.print("Exception in thread \"main\" {s}", .{exception.class_name});
        if (exception.message) |message| try w.print(": {s}", .{message});
        try w.writeByte('\n');
        var index = vm.frames.items.len;
        while (index > 0) {
            index -= 1;
            const function = vm.program.functions[vm.frames.items[index].function];
            const class = vm.program.classes[function.class];
            const file = if (class.source_path) |path| std.fs.path.basename(path) else "Unknown Source";
            try w.print("\tat {s}.{s}({s})\n", .{ class.name, function.name, file });
        }
    }

    fn pushFrame(vm: *Vm, function_id: u32, return_to: ?u32, initializes: ?u32) Allocator.Error!void {
        const function = vm.program.functions[function_id];
        const base: u32 = @intCast(vm.registers.items.len);
        try vm.registers.appendNTimes(vm.gpa, 0, function.register_count);
        try vm.frames.append(vm.gpa, .{ .function = function_id, .pc = 0, .base = base, .return_to = return_to, .initializes = initializes });
    }

    fn initClass(vm: *Vm, class: u32) Allocator.Error!void {
        if (vm.class_states[class] != .uninitialized) return;
        const static_init = vm.program.classes[class].static_init orelse {
            vm.class_states[class] = .initialized;
            return;
        };
        vm.class_states[class] = .initializing;
        try vm.pushFrame(static_init, null, class);
    }

    fn tick(vm: *Vm) void {
        vm.budget -= 1;
        if (vm.budget == 0) vm.budget = quantum;
    }

    pub fn identityHash(vm: *Vm, ref: Ref) u32 {
        const header = vm.heap.header(ref);
        if (header.hash == 0) {
            vm.next_hash ^= vm.next_hash << 13;
            vm.next_hash ^= vm.next_hash >> 17;
            vm.next_hash ^= vm.next_hash << 5;
            header.hash = (vm.next_hash & 0x7FFFFFFF) | 1;
        }
        return header.hash;
    }

    pub fn stringFromAscii(vm: *Vm, text: []const u8) Allocator.Error!u64 {
        return try vm.heap.newStringFromAscii(builtins.string_id, text);
    }

    pub fn toStringRef(vm: *Vm, ref: Ref) Allocator.Error!Ref {
        if (ref == heap_module.null_ref) return vm.heap.newStringFromAscii(builtins.string_id, "null");
        const class = vm.heap.classOf(ref);
        if (class == builtins.string_id) return ref;
        var buffer: [256]u8 = undefined;
        const text = std.fmt.bufPrint(&buffer, "{s}@{x}", .{ vm.program.classes[class].name, vm.identityHash(ref) }) catch unreachable;
        return vm.heap.newStringFromAscii(builtins.string_id, text);
    }

    fn interpret(vm: *Vm) Error!void {
        while (vm.frames.items.len > 0) {
            const frame = &vm.frames.items[vm.frames.items.len - 1];
            const function = &vm.program.functions[frame.function];
            const instr = function.code[frame.pc];
            frame.pc += 1;
            const r = vm.registers.items[frame.base..];
            const a = instr.a;
            const b = instr.b;
            const c = instr.c;
            switch (instr.op) {
                .mov => r[a] = r[b],
                .load_const => r[a] = function.constants[b],
                .load_string => r[a] = vm.string_refs[instr.wide()],
                .load_null => r[a] = 0,

                .add_i32 => r[a] = fromI32(asI32(r[b]) +% asI32(r[c])),
                .sub_i32 => r[a] = fromI32(asI32(r[b]) -% asI32(r[c])),
                .mul_i32 => r[a] = fromI32(asI32(r[b]) *% asI32(r[c])),
                .div_i32 => r[a] = fromI32(try vm.divide(i32, asI32(r[b]), asI32(r[c]))),
                .rem_i32 => r[a] = fromI32(try vm.remainder(i32, asI32(r[b]), asI32(r[c]))),
                .and_i32 => r[a] = fromI32(asI32(r[b]) & asI32(r[c])),
                .or_i32 => r[a] = fromI32(asI32(r[b]) | asI32(r[c])),
                .xor_i32 => r[a] = fromI32(asI32(r[b]) ^ asI32(r[c])),
                .shl_i32 => r[a] = fromI32(@bitCast(@as(u32, @bitCast(asI32(r[b]))) << @as(u5, @truncate(r[c])))),
                .shr_i32 => r[a] = fromI32(asI32(r[b]) >> @as(u5, @truncate(r[c]))),
                .ushr_i32 => r[a] = fromI32(@bitCast(@as(u32, @bitCast(asI32(r[b]))) >> @as(u5, @truncate(r[c])))),
                .neg_i32 => r[a] = fromI32(-%asI32(r[b])),
                .not_i32 => r[a] = fromI32(~asI32(r[b])),

                .add_i64 => r[a] = fromI64(asI64(r[b]) +% asI64(r[c])),
                .sub_i64 => r[a] = fromI64(asI64(r[b]) -% asI64(r[c])),
                .mul_i64 => r[a] = fromI64(asI64(r[b]) *% asI64(r[c])),
                .div_i64 => r[a] = fromI64(try vm.divide(i64, asI64(r[b]), asI64(r[c]))),
                .rem_i64 => r[a] = fromI64(try vm.remainder(i64, asI64(r[b]), asI64(r[c]))),
                .and_i64 => r[a] = r[b] & r[c],
                .or_i64 => r[a] = r[b] | r[c],
                .xor_i64 => r[a] = r[b] ^ r[c],
                .shl_i64 => r[a] = r[b] << @as(u6, @truncate(r[c])),
                .shr_i64 => r[a] = fromI64(asI64(r[b]) >> @as(u6, @truncate(r[c]))),
                .ushr_i64 => r[a] = r[b] >> @as(u6, @truncate(r[c])),
                .neg_i64 => r[a] = fromI64(-%asI64(r[b])),
                .not_i64 => r[a] = ~r[b],

                .add_f32 => r[a] = fromF32(asF32(r[b]) + asF32(r[c])),
                .sub_f32 => r[a] = fromF32(asF32(r[b]) - asF32(r[c])),
                .mul_f32 => r[a] = fromF32(asF32(r[b]) * asF32(r[c])),
                .div_f32 => r[a] = fromF32(asF32(r[b]) / asF32(r[c])),
                .rem_f32 => r[a] = fromF32(@rem(asF32(r[b]), asF32(r[c]))),
                .neg_f32 => r[a] = fromF32(-asF32(r[b])),

                .add_f64 => r[a] = fromF64(asF64(r[b]) + asF64(r[c])),
                .sub_f64 => r[a] = fromF64(asF64(r[b]) - asF64(r[c])),
                .mul_f64 => r[a] = fromF64(asF64(r[b]) * asF64(r[c])),
                .div_f64 => r[a] = fromF64(asF64(r[b]) / asF64(r[c])),
                .rem_f64 => r[a] = fromF64(@rem(asF64(r[b]), asF64(r[c]))),
                .neg_f64 => r[a] = fromF64(-asF64(r[b])),

                .eq_i32 => r[a] = @intFromBool(asI32(r[b]) == asI32(r[c])),
                .ne_i32 => r[a] = @intFromBool(asI32(r[b]) != asI32(r[c])),
                .lt_i32 => r[a] = @intFromBool(asI32(r[b]) < asI32(r[c])),
                .le_i32 => r[a] = @intFromBool(asI32(r[b]) <= asI32(r[c])),
                .gt_i32 => r[a] = @intFromBool(asI32(r[b]) > asI32(r[c])),
                .ge_i32 => r[a] = @intFromBool(asI32(r[b]) >= asI32(r[c])),
                .eq_i64 => r[a] = @intFromBool(r[b] == r[c]),
                .ne_i64 => r[a] = @intFromBool(r[b] != r[c]),
                .lt_i64 => r[a] = @intFromBool(asI64(r[b]) < asI64(r[c])),
                .le_i64 => r[a] = @intFromBool(asI64(r[b]) <= asI64(r[c])),
                .gt_i64 => r[a] = @intFromBool(asI64(r[b]) > asI64(r[c])),
                .ge_i64 => r[a] = @intFromBool(asI64(r[b]) >= asI64(r[c])),
                .eq_f32 => r[a] = @intFromBool(asF32(r[b]) == asF32(r[c])),
                .ne_f32 => r[a] = @intFromBool(asF32(r[b]) != asF32(r[c])),
                .lt_f32 => r[a] = @intFromBool(asF32(r[b]) < asF32(r[c])),
                .le_f32 => r[a] = @intFromBool(asF32(r[b]) <= asF32(r[c])),
                .gt_f32 => r[a] = @intFromBool(asF32(r[b]) > asF32(r[c])),
                .ge_f32 => r[a] = @intFromBool(asF32(r[b]) >= asF32(r[c])),
                .eq_f64 => r[a] = @intFromBool(asF64(r[b]) == asF64(r[c])),
                .ne_f64 => r[a] = @intFromBool(asF64(r[b]) != asF64(r[c])),
                .lt_f64 => r[a] = @intFromBool(asF64(r[b]) < asF64(r[c])),
                .le_f64 => r[a] = @intFromBool(asF64(r[b]) <= asF64(r[c])),
                .gt_f64 => r[a] = @intFromBool(asF64(r[b]) > asF64(r[c])),
                .ge_f64 => r[a] = @intFromBool(asF64(r[b]) >= asF64(r[c])),
                .eq_ref => r[a] = @intFromBool(r[b] == r[c]),
                .ne_ref => r[a] = @intFromBool(r[b] != r[c]),
                .not_bool => r[a] = r[b] ^ 1,

                .i2l => r[a] = fromI64(asI32(r[b])),
                .i2f => r[a] = fromF32(@floatFromInt(asI32(r[b]))),
                .i2d => r[a] = fromF64(@floatFromInt(asI32(r[b]))),
                .l2i => r[a] = fromI32(@truncate(asI64(r[b]))),
                .l2f => r[a] = fromF32(@floatFromInt(asI64(r[b]))),
                .l2d => r[a] = fromF64(@floatFromInt(asI64(r[b]))),
                .f2i => r[a] = fromI32(floatToInt(i32, asF32(r[b]))),
                .f2l => r[a] = fromI64(floatToInt(i64, asF32(r[b]))),
                .f2d => r[a] = fromF64(asF32(r[b])),
                .d2i => r[a] = fromI32(floatToInt(i32, asF64(r[b]))),
                .d2l => r[a] = fromI64(floatToInt(i64, asF64(r[b]))),
                .d2f => r[a] = fromF32(@floatCast(asF64(r[b]))),
                .i2b => r[a] = fromI32(@as(i8, @truncate(asI32(r[b])))),
                .i2c => r[a] = @as(u16, @truncate(r[b])),
                .i2s => r[a] = fromI32(@as(i16, @truncate(asI32(r[b])))),

                .jump => vm.jumpTo(frame, instr.wide()),
                .jump_if => if (r[a] != 0) vm.jumpTo(frame, instr.wide()),
                .jump_if_not => if (r[a] == 0) vm.jumpTo(frame, instr.wide()),

                .get_static => r[a] = vm.statics[b],
                .put_static => vm.statics[b] = r[a],
                .init_class => try vm.initClass(b),

                .call => {
                    const callee = vm.program.functions[b];
                    const argument_start = frame.base + c;
                    const return_to = frame.base + a;
                    try vm.pushFrame(b, return_to, null);
                    const new_base = vm.frames.items[vm.frames.items.len - 1].base;
                    const all = vm.registers.items;
                    @memcpy(all[new_base..][0..callee.param_count], all[argument_start..][0..callee.param_count]);
                    vm.tick();
                },
                .call_native => r[a] = try natives.invoke(vm, @fromBackingInt(@intCast(b)), r[c..][0..native_arity[b]]),
                .ret, .ret_void => {
                    const value = r[a];
                    const finished = vm.frames.pop().?;
                    vm.registers.shrinkRetainingCapacity(finished.base);
                    if (instr.op == .ret) if (finished.return_to) |slot| {
                        vm.registers.items[slot] = value;
                    };
                    if (finished.initializes) |class| vm.class_states[class] = .initialized;
                },

                .str_i32 => r[a] = try vm.formatted("{d}", .{asI32(r[b])}),
                .str_i64 => r[a] = try vm.formatted("{d}", .{asI64(r[b])}),
                .str_f32 => r[a] = try vm.formattedFloat(asF32(r[b])),
                .str_f64 => r[a] = try vm.formattedFloat(asF64(r[b])),
                .str_bool => r[a] = try vm.stringFromAscii(if (r[b] != 0) "true" else "false"),
                .str_char => r[a] = try vm.heap.newString(builtins.string_id, &.{@truncate(r[b])}),
                .str_ref => r[a] = try vm.toStringRef(@truncate(r[b])),
                .concat => r[a] = try vm.heap.concatStrings(builtins.string_id, @truncate(r[b]), @truncate(r[c])),
            }
        }
    }

    fn jumpTo(vm: *Vm, frame: *Frame, target: u32) void {
        if (target < frame.pc) vm.tick();
        frame.pc = target;
    }

    fn divide(vm: *Vm, comptime T: type, lhs: T, rhs: T) Error!T {
        if (rhs == 0) return vm.throw("java.lang.ArithmeticException", "/ by zero", .{});
        if (rhs == -1) return -%lhs;
        return @divTrunc(lhs, rhs);
    }

    fn remainder(vm: *Vm, comptime T: type, lhs: T, rhs: T) Error!T {
        if (rhs == 0) return vm.throw("java.lang.ArithmeticException", "/ by zero", .{});
        if (rhs == -1) return 0;
        return @rem(lhs, rhs);
    }

    fn formatted(vm: *Vm, comptime text_format: []const u8, args: anytype) Allocator.Error!u64 {
        var buffer: [32]u8 = undefined;
        return vm.stringFromAscii(std.fmt.bufPrint(&buffer, text_format, args) catch unreachable);
    }

    fn formattedFloat(vm: *Vm, value: anytype) Allocator.Error!u64 {
        var buffer: [64]u8 = undefined;
        return vm.stringFromAscii(format.floating(&buffer, value));
    }
};

pub fn asI32(value: u64) i32 {
    return @bitCast(@as(u32, @truncate(value)));
}

pub fn asI64(value: u64) i64 {
    return @bitCast(value);
}

pub fn asF32(value: u64) f32 {
    return @bitCast(@as(u32, @truncate(value)));
}

pub fn asF64(value: u64) f64 {
    return @bitCast(value);
}

pub fn fromI32(value: i32) u64 {
    return @bitCast(@as(i64, value));
}

pub fn fromI64(value: i64) u64 {
    return @bitCast(value);
}

pub fn fromF32(value: f32) u64 {
    return @as(u32, @bitCast(value));
}

pub fn fromF64(value: f64) u64 {
    return @bitCast(value);
}

pub fn floatToInt(comptime I: type, value: anytype) I {
    if (std.math.isNan(value)) return 0;
    const F = @TypeOf(value);
    if (value >= @as(F, @floatFromInt(std.math.maxInt(I)))) return std.math.maxInt(I);
    if (value <= @as(F, @floatFromInt(std.math.minInt(I)))) return std.math.minInt(I);
    return @intFromFloat(@trunc(value));
}

test "float to int conversions saturate like Java" {
    try std.testing.expectEqual(@as(i32, 0), floatToInt(i32, std.math.nan(f64)));
    try std.testing.expectEqual(@as(i32, std.math.maxInt(i32)), floatToInt(i32, @as(f64, 1e20)));
    try std.testing.expectEqual(@as(i32, std.math.minInt(i32)), floatToInt(i32, -std.math.inf(f32)));
    try std.testing.expectEqual(@as(i32, -3), floatToInt(i32, @as(f64, -3.9)));
    try std.testing.expectEqual(@as(i64, std.math.maxInt(i64)), floatToInt(i64, @as(f32, 1e30)));
}
