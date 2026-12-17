const builtins = @import("../builtins.zig");

pub const Reg = u16;

pub const Op = enum(u8) {
    mov,
    load_const,
    load_string,
    load_null,

    add_i32,
    sub_i32,
    mul_i32,
    div_i32,
    rem_i32,
    and_i32,
    or_i32,
    xor_i32,
    shl_i32,
    shr_i32,
    ushr_i32,
    neg_i32,
    not_i32,

    add_i64,
    sub_i64,
    mul_i64,
    div_i64,
    rem_i64,
    and_i64,
    or_i64,
    xor_i64,
    shl_i64,
    shr_i64,
    ushr_i64,
    neg_i64,
    not_i64,

    add_f32,
    sub_f32,
    mul_f32,
    div_f32,
    rem_f32,
    neg_f32,

    add_f64,
    sub_f64,
    mul_f64,
    div_f64,
    rem_f64,
    neg_f64,

    eq_i32,
    ne_i32,
    lt_i32,
    le_i32,
    gt_i32,
    ge_i32,
    eq_i64,
    ne_i64,
    lt_i64,
    le_i64,
    gt_i64,
    ge_i64,
    eq_f32,
    ne_f32,
    lt_f32,
    le_f32,
    gt_f32,
    ge_f32,
    eq_f64,
    ne_f64,
    lt_f64,
    le_f64,
    gt_f64,
    ge_f64,
    eq_ref,
    ne_ref,
    not_bool,

    i2l,
    i2f,
    i2d,
    l2i,
    l2f,
    l2d,
    f2i,
    f2l,
    f2d,
    d2i,
    d2l,
    d2f,
    i2b,
    i2c,
    i2s,

    jump,
    jump_if,
    jump_if_not,

    get_static,
    put_static,
    init_class,

    call,
    call_native,
    ret,
    ret_void,

    str_i32,
    str_i64,
    str_f32,
    str_f64,
    str_bool,
    str_char,
    str_ref,
    concat,
};

pub const Instr = struct {
    op: Op,
    a: Reg = 0,
    b: u16 = 0,
    c: u16 = 0,

    pub fn withWide(op: Op, a: Reg, value: u32) Instr {
        return .{ .op = op, .a = a, .b = @truncate(value), .c = @truncate(value >> 16) };
    }

    pub fn wide(instr: Instr) u32 {
        return @as(u32, instr.b) | (@as(u32, instr.c) << 16);
    }
};

pub const Function = struct {
    name: []const u8,
    class: u32,
    code: []const Instr,
    constants: []const u64,
    register_count: u16,
    param_count: u16,
    native: ?builtins.Native,
};

pub const Class = struct {
    name: []const u8,
    source_path: ?[]const u8,
    static_init: ?u32,
};

pub const BuiltinStatic = struct {
    field: u32,
    value: builtins.StaticValue,
};

pub const Program = struct {
    functions: []const Function,
    classes: []const Class,
    strings: []const []const u16,
    static_count: u32,
    builtin_statics: []const BuiltinStatic,
    main: u32,
};
