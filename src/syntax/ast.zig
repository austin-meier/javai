pub const Span = struct {
    start: u32,
    end: u32,
};

pub const Name = struct {
    text: []const u8,
    span: Span,
};

pub const QualifiedName = struct {
    parts: []const Name,
    span: Span,
};

pub const CompilationUnit = struct {
    package: ?Package,
    imports: []const Import,
    members: []const Member,
};

pub const Package = struct {
    annotations: []const Annotation,
    name: QualifiedName,
};

pub const Import = struct {
    kind: Kind,
    name: QualifiedName,
    on_demand: bool,
    span: Span,

    pub const Kind = enum { single, static, module };
};

pub const Modifiers = struct {
    flags: Flags = .{},
    annotations: []const Annotation = &.{},

    pub const Flags = packed struct {
        public: bool = false,
        protected: bool = false,
        private: bool = false,
        static: bool = false,
        final: bool = false,
        abstract: bool = false,
        native: bool = false,
        synchronized: bool = false,
        transient: bool = false,
        @"volatile": bool = false,
        strictfp: bool = false,
        default: bool = false,
        sealed: bool = false,
        non_sealed: bool = false,
        @"comptime": bool = false,
        generated: bool = false,
    };

    pub fn isEmpty(modifiers: Modifiers) bool {
        return modifiers.flags == Flags{} and modifiers.annotations.len == 0;
    }
};

pub const Annotation = struct {
    name: QualifiedName,
    arguments: Arguments,
    span: Span,

    pub const Arguments = union(enum) {
        marker,
        single: ElementValue,
        named: []const Pair,
    };

    pub const Pair = struct {
        name: Name,
        value: ElementValue,
    };
};

pub const ElementValue = union(enum) {
    expr: *const Expr,
    annotation: *const Annotation,
    array: []const ElementValue,
};

pub const TypeDecl = struct {
    kind: Kind,
    modifiers: Modifiers,
    name: Name,
    type_params: []const TypeParam,
    components: []const Param,
    extends: []const Type,
    implements: []const Type,
    permits: []const Type,
    constants: []const EnumConstant,
    members: []const Member,
    span: Span,

    pub const Kind = enum { class, interface, @"enum", record, annotation };
};

pub const TypeParam = struct {
    annotations: []const Annotation,
    name: Name,
    bounds: []const Type,
};

pub const EnumConstant = struct {
    annotations: []const Annotation,
    name: Name,
    arguments: ?[]const *const Expr,
    body: ?[]const Member,
    span: Span,
};

pub const Member = union(enum) {
    field: Field,
    method: Method,
    constructor: Constructor,
    initializer: Initializer,
    type: *const TypeDecl,
};

pub const Field = struct {
    modifiers: Modifiers,
    type: Type,
    declarators: []const Declarator,
    span: Span,
};

pub const Declarator = struct {
    name: Name,
    dims: u32,
    init: ?*const Expr,
};

pub const Method = struct {
    modifiers: Modifiers,
    type_params: []const TypeParam,
    return_type: Type,
    name: Name,
    params: []const Param,
    throws: []const Type,
    body: ?Block,
    default_value: ?ElementValue,
    span: Span,
};

pub const Constructor = struct {
    modifiers: Modifiers,
    type_params: []const TypeParam,
    name: Name,
    params: ?[]const Param,
    throws: []const Type,
    body: Block,
    span: Span,
};

pub const Initializer = struct {
    static: bool,
    body: Block,
};

pub const Param = struct {
    modifiers: Modifiers,
    type: Type,
    variadic: bool,
    name: Name,
};

pub const Type = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        primitive: Primitive,
        named: []const Segment,
        array: *const Type,
        wildcard: ?Bound,
        capture: Name,
        annotated: Annotated,
    };

    pub const Primitive = enum { boolean, byte, short, int, long, char, float, double, void };

    pub const Segment = struct {
        name: Name,
        arguments: ?[]const Type,
    };

    pub const Bound = struct {
        kind: enum { extends, super },
        type: *const Type,
    };

    pub const Annotated = struct {
        annotations: []const Annotation,
        type: *const Type,
    };
};

pub const Block = struct {
    statements: []const Stmt,
    span: Span,
};

pub const Stmt = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        block: Block,
        local: Local,
        local_type: *const TypeDecl,
        expr: *const Expr,
        @"if": If,
        @"while": While,
        do_while: While,
        @"for": For,
        for_each: ForEach,
        @"return": ?*const Expr,
        @"break": ?Name,
        @"continue": ?Name,
        throw: *const Expr,
        yield: *const Expr,
        labeled: Labeled,
        @"switch": Switch,
        @"comptime": *const Stmt,
        @"try": Try,
        synchronized: Synchronized,
        assert: Assert,
        empty,
        invalid,
    };
};

pub const Local = struct {
    modifiers: Modifiers,
    type: Type,
    declarators: []const Declarator,
};

pub const If = struct {
    condition: *const Expr,
    then: *const Stmt,
    otherwise: ?*const Stmt,
};

pub const While = struct {
    condition: *const Expr,
    body: *const Stmt,
};

pub const For = struct {
    init: []const Stmt,
    condition: ?*const Expr,
    update: []const *const Expr,
    body: *const Stmt,
};

pub const ForEach = struct {
    modifiers: Modifiers,
    type: Type,
    name: Name,
    iterable: *const Expr,
    body: *const Stmt,
};

pub const Labeled = struct {
    label: Name,
    body: *const Stmt,
};

pub const Switch = struct {
    selector: *const Expr,
    cases: []const Case,
};

pub const Case = struct {
    labels: []const Label,
    guard: ?*const Expr,
    arrow: bool,
    body: []const Stmt,
    span: Span,
};

pub const Label = union(enum) {
    default,
    expr: *const Expr,
    pattern: Pattern,
    type: Type,
};

pub const Pattern = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        binding: Binding,
        record: Record,
        any,
    };

    pub const Binding = struct {
        modifiers: Modifiers,
        type: Type,
        name: Name,
    };

    pub const Record = struct {
        type: Type,
        components: []const Pattern,
    };
};

pub const Try = struct {
    resources: []const Resource,
    body: Block,
    catches: []const Catch,
    finally: ?Block,
};

pub const Resource = union(enum) {
    declaration: ResourceDeclaration,
    expr: *const Expr,
};

pub const ResourceDeclaration = struct {
    modifiers: Modifiers,
    type: Type,
    name: Name,
    init: *const Expr,
};

pub const Catch = struct {
    modifiers: Modifiers,
    types: []const Type,
    name: Name,
    body: Block,
};

pub const Synchronized = struct {
    lock: *const Expr,
    body: Block,
};

pub const Assert = struct {
    condition: *const Expr,
    message: ?*const Expr,
};

pub const Expr = struct {
    span: Span,
    kind: Kind,

    pub const Kind = union(enum) {
        literal: Literal,
        name: Name,
        field: FieldAccess,
        index: Index,
        call: Call,
        constructor_call: ConstructorCall,
        new: New,
        new_array: NewArray,
        array_initializer: []const *const Expr,
        unary: Unary,
        binary: Binary,
        assign: Assign,
        conditional: Conditional,
        cast: Cast,
        instanceof: InstanceOf,
        lambda: Lambda,
        method_ref: MethodRef,
        @"switch": Switch,
        @"comptime": *const Expr,
        this: ?*const Expr,
        super: ?*const Expr,
        class_literal: Type,
        invalid,
    };

    pub const Literal = struct {
        kind: enum { integer, floating, char, string, text_block, true, false, null },
        text: []const u8,
    };

    pub const FieldAccess = struct {
        target: *const Expr,
        name: Name,
    };

    pub const Index = struct {
        target: *const Expr,
        index: *const Expr,
    };

    pub const Call = struct {
        target: ?*const Expr,
        type_arguments: []const Type,
        name: Name,
        arguments: []const *const Expr,
    };

    pub const ConstructorCall = struct {
        kind: enum { this, super },
        qualifier: ?*const Expr,
        arguments: []const *const Expr,
    };

    pub const New = struct {
        outer: ?*const Expr,
        type: Type,
        arguments: []const *const Expr,
        body: ?[]const Member,
    };

    pub const NewArray = struct {
        element: Type,
        dimensions: []const *const Expr,
        extra_dimensions: u32,
        initializer: ?[]const *const Expr,
    };

    pub const Unary = struct {
        op: UnaryOp,
        operand: *const Expr,
    };

    pub const UnaryOp = enum {
        plus,
        negate,
        not,
        complement,
        pre_increment,
        pre_decrement,
        post_increment,
        post_decrement,
    };

    pub const Binary = struct {
        op: BinaryOp,
        lhs: *const Expr,
        rhs: *const Expr,
    };

    pub const BinaryOp = enum {
        logical_or,
        logical_and,
        bit_or,
        bit_xor,
        bit_and,
        equal,
        not_equal,
        less,
        greater,
        less_equal,
        greater_equal,
        shift_left,
        shift_right,
        unsigned_shift_right,
        add,
        subtract,
        multiply,
        divide,
        remainder,
    };

    pub const Assign = struct {
        op: AssignOp,
        target: *const Expr,
        value: *const Expr,
    };

    pub const AssignOp = enum {
        assign,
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
    };

    pub const Conditional = struct {
        condition: *const Expr,
        then: *const Expr,
        otherwise: *const Expr,
    };

    pub const Cast = struct {
        types: []const Type,
        operand: *const Expr,
    };

    pub const InstanceOf = struct {
        operand: *const Expr,
        target: Target,

        pub const Target = union(enum) {
            type: Type,
            pattern: Pattern,
        };
    };

    pub const Lambda = struct {
        params: Params,
        body: Body,

        pub const Params = union(enum) {
            inferred: []const Name,
            typed: []const Param,
        };

        pub const Body = union(enum) {
            expr: *const Expr,
            block: Block,
        };
    };

    pub const MethodRef = struct {
        target: Target,
        type_arguments: []const Type,
        name: Name,

        pub const Target = union(enum) {
            expr: *const Expr,
            type: Type,
        };
    };
};
