pub const Kind = enum { void, boolean, char, int, long, float, double, string, object, print_stream };

pub const Native = enum {
    print_boolean,
    print_char,
    print_int,
    print_long,
    print_float,
    print_double,
    print_string,
    print_object,
    println_empty,
    println_boolean,
    println_char,
    println_int,
    println_long,
    println_float,
    println_double,
    println_string,
    println_object,
    string_length,
    string_char_at,
    string_equals,
    string_is_empty,
    math_abs_int,
    math_abs_long,
    math_abs_double,
    math_max_int,
    math_max_long,
    math_max_double,
    math_min_int,
    math_min_long,
    math_min_double,
    math_sqrt,
    math_pow,
    system_nano_time,
    system_current_time_millis,
};

pub const Method = struct {
    name: []const u8,
    static: bool,
    params: []const Kind,
    returns: Kind,
    native: Native,
};

pub const StaticValue = enum { system_out };

pub const Field = struct {
    name: []const u8,
    type: Kind,
    value: StaticValue,
};

pub const Class = struct {
    name: []const u8,
    package: []const u8,
    has_superclass: bool,
    methods: []const Method,
    fields: []const Field,
};

pub const object_id = 0;
pub const string_id = 1;
pub const system_id = 2;
pub const print_stream_id = 3;
pub const math_id = 4;

pub const classes = [_]Class{
    .{ .name = "Object", .package = "java.lang", .has_superclass = false, .methods = &.{}, .fields = &.{} },
    .{
        .name = "String",
        .package = "java.lang",
        .has_superclass = true,
        .methods = &.{
            instance("length", &.{}, .int, .string_length),
            instance("charAt", &.{.int}, .char, .string_char_at),
            instance("equals", &.{.object}, .boolean, .string_equals),
            instance("isEmpty", &.{}, .boolean, .string_is_empty),
        },
        .fields = &.{},
    },
    .{
        .name = "System",
        .package = "java.lang",
        .has_superclass = true,
        .methods = &.{
            static("nanoTime", &.{}, .long, .system_nano_time),
            static("currentTimeMillis", &.{}, .long, .system_current_time_millis),
        },
        .fields = &.{.{ .name = "out", .type = .print_stream, .value = .system_out }},
    },
    .{
        .name = "PrintStream",
        .package = "java.io",
        .has_superclass = true,
        .methods = &.{
            instance("print", &.{.boolean}, .void, .print_boolean),
            instance("print", &.{.char}, .void, .print_char),
            instance("print", &.{.int}, .void, .print_int),
            instance("print", &.{.long}, .void, .print_long),
            instance("print", &.{.float}, .void, .print_float),
            instance("print", &.{.double}, .void, .print_double),
            instance("print", &.{.string}, .void, .print_string),
            instance("print", &.{.object}, .void, .print_object),
            instance("println", &.{}, .void, .println_empty),
            instance("println", &.{.boolean}, .void, .println_boolean),
            instance("println", &.{.char}, .void, .println_char),
            instance("println", &.{.int}, .void, .println_int),
            instance("println", &.{.long}, .void, .println_long),
            instance("println", &.{.float}, .void, .println_float),
            instance("println", &.{.double}, .void, .println_double),
            instance("println", &.{.string}, .void, .println_string),
            instance("println", &.{.object}, .void, .println_object),
        },
        .fields = &.{},
    },
    .{
        .name = "Math",
        .package = "java.lang",
        .has_superclass = true,
        .methods = &.{
            static("abs", &.{.int}, .int, .math_abs_int),
            static("abs", &.{.long}, .long, .math_abs_long),
            static("abs", &.{.double}, .double, .math_abs_double),
            static("max", &.{ .int, .int }, .int, .math_max_int),
            static("max", &.{ .long, .long }, .long, .math_max_long),
            static("max", &.{ .double, .double }, .double, .math_max_double),
            static("min", &.{ .int, .int }, .int, .math_min_int),
            static("min", &.{ .long, .long }, .long, .math_min_long),
            static("min", &.{ .double, .double }, .double, .math_min_double),
            static("sqrt", &.{.double}, .double, .math_sqrt),
            static("pow", &.{ .double, .double }, .double, .math_pow),
        },
        .fields = &.{},
    },
};

fn instance(name: []const u8, params: []const Kind, returns: Kind, native: Native) Method {
    return .{ .name = name, .static = false, .params = params, .returns = returns, .native = native };
}

fn static(name: []const u8, params: []const Kind, returns: Kind, native: Native) Method {
    return .{ .name = name, .static = true, .params = params, .returns = returns, .native = native };
}
