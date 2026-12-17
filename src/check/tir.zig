const ast = @import("../syntax/ast.zig");
const types = @import("types.zig");

pub const Type = types.Type;
pub const ClassId = types.ClassId;
pub const MethodId = u32;
pub const FieldId = u32;
pub const LocalId = u32;
pub const TargetId = u32;
pub const Span = ast.Span;

pub const Program = struct {
    classes: []const Class,
    methods: []const Method,
    fields: []const Field,
};

pub const ClassKind = enum { class, interface };

pub const Class = struct {
    name: []const u8,
    binary_name: []const u8,
    package: []const u8,
    kind: ClassKind,
    abstract: bool,
    superclass: ?ClassId,
    interfaces: []const ClassId,
    source_path: ?[]const u8,
    source_text: []const u8 = "",
    library: bool = false,
    methods: []const MethodId,
    fields: []const FieldId,
    static_init: ?MethodId,
    type_params: []const *const types.TypeVar,
    implementations: []const Implementation,
    var_types: []const VarType,
    origin: ?ClassId = null,
    lambda: ?Lambda = null,
};

pub const Lambda = struct {
    outer: ClassId,
    method: []const u8,
    offset: u32,
    reference: bool,
};

pub const VarType = struct {
    variable: *const types.TypeVar,
    type: Type,
};

pub const RuntimeType = union(enum) {
    fixed: Type,
    dynamic: *const Expr,
    instantiate: Instantiate,
    array: *const RuntimeType,

    pub const Instantiate = struct {
        class: ClassId,
        args: []const RuntimeType,
    };
};

pub const TypeArg = struct {
    object: *const Expr,
    variable: *const types.TypeVar,
};

pub const CastRuntime = struct {
    operand: *const Expr,
    target: RuntimeType,
};

pub const Implementation = struct {
    interface_method: MethodId,
    method: MethodId,
};

pub const MethodKind = enum { static, instance, constructor };

pub const Method = struct {
    name: []const u8,
    owner: ClassId,
    kind: MethodKind,
    abstract: bool,
    private: bool,
    params: []const Type,
    return_type: Type,
    body: Body,
    span: Span,
    type_params: []const *const types.TypeVar = &.{},
    overrides: []const MethodId = &.{},
    return_nullness: Nullness = .unspecified,
    param_nullness: []const Nullness = &.{},
    variadic: bool = false,
    generated: bool = false,
    access: Access = .public,

    pub fn isStatic(method: Method) bool {
        return method.kind == .static;
    }
};

pub const Body = union(enum) {
    native,
    code: Code,
    unchecked,
};

pub const Code = struct {
    locals: []const Local,
    param_count: u32,
    statements: []const Stmt,
    target_count: u32,
};

pub const Local = struct {
    name: []const u8,
    type: Type,
};

pub const Nullness = enum { unspecified, nullable, non_null };

pub const Access = enum { public, protected, package, private };

pub const Field = struct {
    name: []const u8,
    owner: ClassId,
    type: Type,
    static: bool,
    nullness: Nullness = .unspecified,
    access: Access = .public,
    span: Span,
};

pub const Stmt = union(enum) {
    expr: *const Expr,
    local: LocalInit,
    block: []const Stmt,
    @"if": If,
    loop: Loop,
    labeled: Labeled,
    @"break": TargetId,
    @"continue": TargetId,
    @"return": ?*const Expr,
    throw: *const Expr,
    @"try": Try,
    @"switch": Switch,
    yield: *Yield,
};

pub const LocalInit = struct {
    local: LocalId,
    value: ?*const Expr,
};

pub const If = struct {
    condition: *const Expr,
    then: *const Stmt,
    otherwise: ?*const Stmt,
};

pub const Loop = struct {
    target: TargetId,
    test_first: bool,
    init: []const Stmt,
    condition: ?*const Expr,
    update: []const *const Expr,
    body: *const Stmt,
};

pub const Labeled = struct {
    target: TargetId,
    body: *const Stmt,
};

pub const Try = struct {
    body: []const Stmt,
    catches: []const Catch,
    finally: ?[]const Stmt,
};

pub const Catch = struct {
    types: []const Type,
    local: LocalId,
    body: []const Stmt,
};

pub const Switch = struct {
    target: TargetId,
    selector: *const Expr,
    kind: SwitchKind,
    cases: []const Case,
    result: ?LocalId,
    subject: ?LocalId = null,
    exhaustive: bool = false,
};

pub const SwitchKind = enum { integral, string, reference };

pub const Case = struct {
    labels: []const CaseLabel,
    guard: ?*const Expr,
    body: []const Stmt,
    arrow: bool,
};

pub const CaseLabel = union(enum) {
    default,
    null,
    int: i32,
    string: []const u16,
    constant: *const Expr,
    type_test: TypeTest,
    matches: *const Expr,
};

pub const TypeTest = struct {
    type: Type,
    binding: ?LocalId,
};

pub const Yield = struct {
    target: TargetId,
    value: *const Expr,
};

pub const Expr = struct {
    type: Type,
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        constant: Constant,
        local: LocalId,
        static_field: FieldId,
        field: FieldAccess,
        index: Index,
        array_length: *const Expr,
        convert: *const Expr,
        unary: Unary,
        binary: Binary,
        logical: Logical,
        concat: []const *const Expr,
        conditional: Conditional,
        assign: Assign,
        compound_assign: CompoundAssign,
        increment: Increment,
        call: Call,
        new_object: NewObject,
        new_array: NewArray,
        array_literal: []const *const Expr,
        instanceof: InstanceOf,
        cast: *const Expr,
        cast_runtime: CastRuntime,
        type_arg: TypeArg,
        class_literal: RuntimeType,
        bind: Bind,
        baked: *const Baked,
        switch_value: *const Switch,
    };
};

pub const Constant = union(enum) {
    boolean: bool,
    char: u16,
    int: i32,
    long: i64,
    float: f32,
    double: f64,
    string: []const u16,
    null,
};

pub const FieldAccess = struct {
    object: *const Expr,
    field: FieldId,
};

pub const Index = struct {
    array: *const Expr,
    index: *const Expr,
};

pub const Unary = struct {
    op: enum { negate, complement, not },
    operand: *const Expr,
};

pub const BinaryOp = enum {
    add,
    subtract,
    multiply,
    divide,
    remainder,
    bit_and,
    bit_or,
    bit_xor,
    shift_left,
    shift_right,
    unsigned_shift_right,
    equal,
    not_equal,
    less,
    less_equal,
    greater,
    greater_equal,

    pub fn isComparison(op: BinaryOp) bool {
        return switch (op) {
            .equal, .not_equal, .less, .less_equal, .greater, .greater_equal => true,
            else => false,
        };
    }

    pub fn isShift(op: BinaryOp) bool {
        return op == .shift_left or op == .shift_right or op == .unsigned_shift_right;
    }
};

pub const Binary = struct {
    op: BinaryOp,
    operand_type: Type,
    lhs: *const Expr,
    rhs: *const Expr,
};

pub const Logical = struct {
    op: enum { @"and", @"or" },
    lhs: *const Expr,
    rhs: *const Expr,
};

pub const Conditional = struct {
    condition: *const Expr,
    then: *const Expr,
    otherwise: *const Expr,
};

pub const Target = union(enum) {
    local: LocalId,
    static_field: FieldId,
    field: FieldAccess,
    index: Index,
};

pub const Assign = struct {
    target: Target,
    value: *const Expr,
};

pub const Boxing = struct {
    primitive: Type,
    unbox: MethodId,
    box: MethodId,
};

pub const CompoundAssign = struct {
    target: Target,
    op: BinaryOp,
    operation_type: Type,
    value: *const Expr,
    concat: bool,
    boxing: ?Boxing = null,
};

pub const Increment = struct {
    target: Target,
    delta: i8,
    prefix: bool,
    boxing: ?Boxing = null,
};

pub const Dispatch = enum { static, special, virtual, interface };

pub const Call = struct {
    method: MethodId,
    dispatch: Dispatch,
    receiver: ?*const Expr,
    arguments: []const *const Expr,
    type_arguments: []const RuntimeType = &.{},
    at: ?u32 = null,
};

pub const NewObject = struct {
    class: ClassId,
    constructor: MethodId,
    arguments: []const *const Expr,
    runtime: ?RuntimeType = null,
};

pub const NewArray = struct {
    lengths: []const *const Expr,
    element: ?RuntimeType = null,
};

pub const Baked = struct {
    nodes: []const Node,
    root: u32,

    pub const Node = union(enum) {
        string: []const u16,
        object: struct { type: Type, fields: []const FieldValue },
        bytes: struct { type: Type, length: u32, bytes: []const u8 },
        refs: struct { type: Type, items: []const ?u32 },
        static: FieldId,
    };

    pub const FieldValue = struct {
        field: FieldId,
        value: union(enum) { bits: u64, node: ?u32 },
    };
};

pub const Bind = struct {
    local: LocalId,
    value: *const Expr,
};

pub const InstanceOf = struct {
    operand: *const Expr,
    target: Type,
    binding: ?LocalId,
    runtime: ?RuntimeType = null,
};
