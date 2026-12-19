const natives = @import("natives.zig");

pub const Reg = u16;

pub const Op = enum(u8) {
    mov,
    load_const,
    load_string,
    load_null,
    load_baked,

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
    jump_if_null,
    jump_if_not_null,

    get_static,
    put_static,
    init_class,

    get_field_i8,
    get_field_u8,
    get_field_i16,
    get_field_u16,
    get_field_i32,
    get_field_u32,
    get_field_u64,
    put_field_8,
    put_field_16,
    put_field_32,
    put_field_64,

    new_object,
    new_array,
    new_multi_array,
    data,
    array_length,
    array_load_i8,
    array_load_u8,
    array_load_i16,
    array_load_u16,
    array_load_i32,
    array_load_u32,
    array_load_u64,
    array_load_ref,
    array_store_8,
    array_store_16,
    array_store_32,
    array_store_64,
    array_store_ref,

    instanceof,
    checkcast,
    null_check,

    type_arg,
    instantiate,
    array_class,
    new_object_dyn,
    new_array_dyn,
    instanceof_dyn,
    checkcast_dyn,
    class_object,

    call,
    call_virtual,
    call_interface,
    ret,
    ret_void,
    throw,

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

pub const Handler = struct {
    start: u32,
    end: u32,
    target: u32,
    class: ?u32,
    register: Reg,
};

pub const Function = struct {
    name: []const u8,
    class: u32,
    code: []const Instr,
    constants: []const u64,
    handlers: []const Handler,
    register_count: u16,
    param_count: u16,
    native: ?natives.Native,
    abstract: bool,
    instance: bool,
    marks: []const Mark = &.{},
    body: ?u32 = null,
};

pub const Mark = struct {
    pc: u32,
    offset: u32,
};

pub const ClassKind = enum { class, interface, array };

pub const ElementKind = enum {
    boolean,
    byte,
    short,
    char,
    int,
    float,
    long,
    double,
    ref,

    pub fn size(kind: ElementKind) u32 {
        return switch (kind) {
            .boolean, .byte => 1,
            .short, .char => 2,
            .int, .float, .ref => 4,
            .long, .double => 8,
        };
    }
};

pub const ItableEntry = struct {
    method: u32,
    function: u32,
};

pub const Class = struct {
    name: []const u8,
    simple_name: []const u8,
    source_path: ?[]const u8,
    source_text: []const u8 = "",
    static_init: ?u32,
    kind: ClassKind,
    superclass: ?u32,
    interfaces: []const u32,
    instance_size: u32,
    ref_offsets: []const u32,
    vtable: []const u32,
    itable: []const ItableEntry,
    element: ?ElementKind,
    element_class: ?u32,
    base: ?u32 = null,
    origin: ?u32 = null,
    param_count: u32 = 0,
    args: []const u32 = &.{},
    bindings: []const Binding = &.{},
    templates: []const VarTemplate = &.{},
    frame: Frame = .own,
};

pub const Frame = union(enum) {
    own,
    hidden,
    lambda: struct { class: []const u8, method: []const u8 },
};

pub const Binding = struct {
    variable: u32,
    class: u32,
};

pub const VarTemplate = struct {
    variable: u32,
    template: Template,
};

pub const Template = union(enum) {
    param: u32,
    fixed: u32,
    instantiate: Instantiate,
    array: *const Template,

    pub const Instantiate = struct {
        class: u32,
        args: []const Template,
    };
};

pub const WellKnown = struct {
    arithmetic_exception: u32,
    null_pointer_exception: u32,
    array_index_exception: u32,
    string_index_exception: u32,
    negative_array_size_exception: u32,
    class_cast_exception: u32,
    array_store_exception: u32,
    abstract_method_error: u32,
    stack_overflow_error: u32,
    throwable_message_offset: u32,
    throwable_backtrace_offset: u32,
    int_array_class: u32,
    byte_array_class: u32,
    string_array_class: u32,
    describe_function: u32,
    trace_function: u32,
    class_class: u32,
    class_id_offset: u32,
    thread_entry_function: u32,
    thread_name_offset: u32,
    thread_daemon_offset: u32,
};

pub const array_header_size = 16;

pub const Baked = struct {
    nodes: []const Node,
    root: u32,

    pub const Node = union(enum) {
        string: []const u16,
        object: struct { class: u32, slots: []const Slot },
        bytes: struct { class: u32, length: u32, bytes: []const u8 },
        refs: struct { class: u32, items: []const ?u32 },
        static: u32,
    };

    pub const Slot = struct {
        offset: u32,
        size: u8,
        value: union(enum) { bits: u64, node: ?u32 },
    };
};

pub const Program = struct {
    functions: []Function,
    bodies: []const u8 = "",
    classes: []const Class,
    strings: []const []const u16,
    baked: []const Baked,
    field_offsets: []const u32,
    static_count: u32,
    main: u32,
    main_takes_args: bool,
    well_known: WellKnown,
};
