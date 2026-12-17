const std = @import("std");
const builtins = @import("../builtins.zig");
const tir = @import("../check/tir.zig");
const bytecode = @import("bytecode.zig");

const Allocator = std.mem.Allocator;
const Type = tir.Type;
const Reg = bytecode.Reg;
const Op = bytecode.Op;
const Instr = bytecode.Instr;

pub fn lower(arena: Allocator, program: tir.Program, main: tir.MethodId) Allocator.Error!bytecode.Program {
    var strings: StringPool = .{ .arena = arena };
    const functions = try arena.alloc(bytecode.Function, program.methods.len);
    for (program.methods, functions) |method, *function| {
        function.* = switch (method.body) {
            .code => |code| try lowerMethod(arena, program, &strings, method, code),
            .native => |native| placeholder(method, native),
            .unchecked => placeholder(method, null),
        };
    }
    const classes = try arena.alloc(bytecode.Class, program.classes.len);
    for (program.classes, classes) |class, *lowered| lowered.* = .{
        .name = class.name,
        .source_path = class.source_path,
        .static_init = class.static_init,
    };
    var builtin_statics: std.ArrayList(bytecode.BuiltinStatic) = .empty;
    for (program.fields, 0..) |field, id| {
        if (field.builtin_value) |value| try builtin_statics.append(arena, .{ .field = @intCast(id), .value = value });
    }
    return .{
        .functions = functions,
        .classes = classes,
        .strings = strings.list.items,
        .static_count = @intCast(program.fields.len),
        .builtin_statics = builtin_statics.items,
        .main = main,
    };
}

fn placeholder(method: tir.Method, native: ?builtins.Native) bytecode.Function {
    return .{
        .name = method.name,
        .class = method.owner,
        .code = &.{},
        .constants = &.{},
        .register_count = 0,
        .param_count = @intCast(method.params.len),
        .native = native,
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

const Target = struct {
    breaks: std.ArrayList(u32) = .empty,
    continues: std.ArrayList(u32) = .empty,
};

fn lowerMethod(arena: Allocator, program: tir.Program, strings: *StringPool, method: tir.Method, code: tir.Code) Allocator.Error!bytecode.Function {
    const targets = try arena.alloc(Target, code.target_count);
    for (targets) |*target| target.* = .{};
    const local_count: Reg = @intCast(code.locals.len);
    var builder: Builder = .{
        .arena = arena,
        .program = program,
        .strings = strings,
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
        .register_count = builder.max_reg,
        .param_count = @intCast(code.param_count),
        .native = null,
    };
}

const Repr = enum { i32, i64, f32, f64, ref };

fn reprOf(t: Type) Repr {
    return switch (t) {
        .boolean, .byte, .short, .char, .int => .i32,
        .long => .i64,
        .float => .f32,
        .double => .f64,
        .null, .class, .array => .ref,
        .void => unreachable,
    };
}

const Builder = struct {
    arena: Allocator,
    program: tir.Program,
    strings: *StringPool,
    owner: tir.ClassId,
    locals: []const tir.Local,
    targets: []Target,
    code: std.ArrayList(Instr) = .empty,
    constants: std.ArrayList(u64) = .empty,
    next_reg: Reg,
    max_reg: Reg,

    fn emit(b: *Builder, instr: Instr) Allocator.Error!void {
        try b.code.append(b.arena, instr);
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
        const reg = b.next_reg;
        b.next_reg += 1;
        b.max_reg = @max(b.max_reg, b.next_reg);
        return reg;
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
        try b.constants.append(b.arena, bits);
        return @intCast(b.constants.items.len - 1);
    }

    fn ensureInit(b: *Builder, class: tir.ClassId) Allocator.Error!void {
        if (class == b.owner or b.program.classes[class].static_init == null) return;
        try b.emit(.{ .op = .init_class, .b = @intCast(class) });
    }

    fn lowerStmt(b: *Builder, statement: tir.Stmt) Allocator.Error!void {
        const mark = b.next_reg;
        defer b.next_reg = mark;
        switch (statement) {
            .expr => |value| _ = try b.lowerExpr(value, null),
            .local => |init| if (init.value) |value| {
                _ = try b.lowerExpr(value, @intCast(init.local));
            },
            .block => |statements| for (statements) |inner| try b.lowerStmt(inner),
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
                try b.lowerStmt(labeled.body.*);
                b.patchAll(b.targets[labeled.target].breaks.items, b.pc());
            },
            .@"break" => |target| try b.targets[target].breaks.append(b.arena, try b.emitJump(.jump, 0)),
            .@"continue" => |target| try b.targets[target].continues.append(b.arena, try b.emitJump(.jump, 0)),
            .@"return" => |value| if (value) |returned| {
                try b.emit(.{ .op = .ret, .a = try b.lowerExpr(returned, null) });
            } else try b.emit(.{ .op = .ret_void }),
        }
    }

    fn lowerLoop(b: *Builder, loop: tir.Loop) Allocator.Error!void {
        for (loop.init) |init| try b.lowerStmt(init);
        const to_condition: ?u32 = if (loop.test_first) try b.emitJump(.jump, 0) else null;
        const body_start = b.pc();
        try b.lowerStmt(loop.body.*);
        const continue_at = b.pc();
        for (loop.update) |update| {
            const mark = b.next_reg;
            _ = try b.lowerExpr(update, null);
            b.next_reg = mark;
        }
        const condition_at = b.pc();
        if (to_condition) |site| b.patch(site, condition_at);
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

    fn into(b: *Builder, want: ?Reg) Reg {
        return want orelse b.temp();
    }

    fn moveTo(b: *Builder, source: Reg, want: ?Reg) Allocator.Error!Reg {
        const dest = want orelse return source;
        if (dest != source) try b.emit(.{ .op = .mov, .a = dest, .b = source });
        return dest;
    }

    fn lowerExpr(b: *Builder, value: *const tir.Expr, want: ?Reg) Allocator.Error!Reg {
        switch (value.kind) {
            .constant => |constant| return b.lowerConstant(constant, b.into(want)),
            .local => |id| return b.moveTo(@intCast(id), want),
            .static_field => |id| {
                const dest = b.into(want);
                try b.ensureInit(b.program.fields[id].owner);
                try b.emit(.{ .op = .get_static, .a = dest, .b = @intCast(id) });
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
            .logical => |logical| {
                const dest = b.into(want);
                const mark = b.next_reg;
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
            .assign => |assign| switch (assign.target) {
                .local => |id| {
                    _ = try b.lowerExpr(assign.value, @intCast(id));
                    return b.moveTo(@intCast(id), want);
                },
                .static_field => |id| {
                    const result = try b.lowerExpr(assign.value, want);
                    try b.ensureInit(b.program.fields[id].owner);
                    try b.emit(.{ .op = .put_static, .a = result, .b = @intCast(id) });
                    return result;
                },
            },
            .compound_assign => |compound| return b.lowerCompound(value.type, compound, want),
            .increment => |increment| return b.lowerIncrement(value.type, increment, want),
            .call => |invocation| return b.lowerCall(invocation, want),
        }
    }

    fn lowerConstant(b: *Builder, constant: tir.Constant, dest: Reg) Allocator.Error!Reg {
        const bits: u64 = switch (constant) {
            .string => |units| {
                try b.emit(Instr.withWide(.load_string, dest, try b.strings.intern(units)));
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
        const op: Op = switch (value.type) {
            .boolean => .str_bool,
            .char => .str_char,
            .byte, .short, .int => .str_i32,
            .long => .str_i64,
            .float => .str_f32,
            .double => .str_f64,
            else => .str_ref,
        };
        try b.emit(.{ .op = op, .a = dest, .b = source });
    }

    fn loadTarget(b: *Builder, target: tir.Target, dest: Reg) Allocator.Error!void {
        switch (target) {
            .local => |id| try b.emit(.{ .op = .mov, .a = dest, .b = @intCast(id) }),
            .static_field => |id| {
                try b.ensureInit(b.program.fields[id].owner);
                try b.emit(.{ .op = .get_static, .a = dest, .b = @intCast(id) });
            },
        }
    }

    fn storeTarget(b: *Builder, target: tir.Target, source: Reg) Allocator.Error!void {
        switch (target) {
            .local => |id| if (id != source) try b.emit(.{ .op = .mov, .a = @intCast(id), .b = source }),
            .static_field => |id| try b.emit(.{ .op = .put_static, .a = source, .b = @intCast(id) }),
        }
    }

    fn targetType(b: *const Builder, target: tir.Target) Type {
        return switch (target) {
            .local => |id| b.locals[id].type,
            .static_field => |id| b.program.fields[id].type,
        };
    }

    fn lowerCompound(b: *Builder, result_type: Type, compound: tir.CompoundAssign, want: ?Reg) Allocator.Error!Reg {
        const dest = b.into(want);
        const mark = b.next_reg;
        const old = b.temp();
        try b.loadTarget(compound.target, old);
        if (compound.concat) {
            const piece = b.temp();
            try b.lowerToString(compound.value, piece);
            try b.emit(.{ .op = .str_ref, .a = old, .b = old });
            try b.emit(.{ .op = .concat, .a = dest, .b = old, .c = piece });
        } else {
            const widened = b.temp();
            try b.emitConvert(result_type, compound.operation_type, old, widened);
            const operand = try b.lowerExpr(compound.value, null);
            try b.emit(.{ .op = binaryOpcode(compound.op, reprOf(compound.operation_type)), .a = widened, .b = widened, .c = operand });
            try b.emitConvert(compound.operation_type, result_type, widened, dest);
        }
        try b.storeTarget(compound.target, dest);
        b.next_reg = mark;
        return dest;
    }

    fn lowerIncrement(b: *Builder, result_type: Type, increment: tir.Increment, want: ?Reg) Allocator.Error!Reg {
        const dest = b.into(want);
        const mark = b.next_reg;
        const current = b.temp();
        try b.loadTarget(increment.target, current);
        if (!increment.prefix and dest != current) try b.emit(.{ .op = .mov, .a = dest, .b = current });
        const operation_type = result_type.unaryPromoted();
        const one = b.temp();
        const delta: i64 = increment.delta;
        const bits: u64 = switch (operation_type) {
            .int, .long => @bitCast(delta),
            .float => @as(u32, @bitCast(@as(f32, @floatFromInt(delta)))),
            .double => @bitCast(@as(f64, @floatFromInt(delta))),
            else => unreachable,
        };
        try b.emit(.{ .op = .load_const, .a = one, .b = try b.constantIndex(bits) });
        try b.emit(.{ .op = binaryOpcode(.add, reprOf(operation_type)), .a = current, .b = current, .c = one });
        try b.emitConvert(operation_type, result_type, current, current);
        try b.storeTarget(increment.target, current);
        if (increment.prefix and dest != current) try b.emit(.{ .op = .mov, .a = dest, .b = current });
        b.next_reg = mark;
        return dest;
    }

    fn lowerCall(b: *Builder, invocation: tir.Call, want: ?Reg) Allocator.Error!Reg {
        const dest = b.into(want);
        const mark = b.next_reg;
        const receiver_count: usize = if (invocation.receiver != null) 1 else 0;
        const first = b.temps(receiver_count + invocation.arguments.len);
        if (invocation.receiver) |receiver| _ = try b.lowerExpr(receiver, first);
        for (invocation.arguments, 0..) |argument, index| {
            _ = try b.lowerExpr(argument, @intCast(first + receiver_count + index));
        }
        const method = b.program.methods[invocation.method];
        switch (method.body) {
            .native => |native| try b.emit(.{ .op = .call_native, .a = dest, .b = @backingInt(native), .c = first }),
            else => {
                try b.ensureInit(method.owner);
                try b.emit(.{ .op = .call, .a = dest, .b = @intCast(invocation.method), .c = first });
            },
        }
        b.next_reg = mark;
        return dest;
    }
};

fn writesLocals(value: *const tir.Expr) bool {
    return switch (value.kind) {
        .constant, .local, .static_field => false,
        .assign => |assign| assign.target == .local or writesLocals(assign.value),
        .compound_assign => |compound| compound.target == .local or writesLocals(compound.value),
        .increment => |increment| increment.target == .local,
        .convert => |operand| writesLocals(operand),
        .unary => |unary| writesLocals(unary.operand),
        .binary => |binary| writesLocals(binary.lhs) or writesLocals(binary.rhs),
        .logical => |logical| writesLocals(logical.lhs) or writesLocals(logical.rhs),
        .conditional => |conditional| writesLocals(conditional.condition) or writesLocals(conditional.then) or writesLocals(conditional.otherwise),
        .concat => |parts| for (parts) |part| {
            if (writesLocals(part)) break true;
        } else false,
        .call => |invocation| for (invocation.arguments) |argument| {
            if (writesLocals(argument)) break true;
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
