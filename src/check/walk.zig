const Error = @import("checker.zig").Error;
const tir = @import("tir.zig");

pub fn statements(visitor: anytype, list: []const tir.Stmt) Error!void {
    for (list) |statement| try oneStatement(visitor, statement);
}

fn oneStatement(visitor: anytype, statement: tir.Stmt) Error!void {
    switch (statement) {
        .expr, .throw => |value| try expression(visitor, value),
        .local => |init| {
            if (init.value) |value| try expression(visitor, value);
            try visitor.writes(init.local);
        },
        .block => |list| try statements(visitor, list),
        .@"if" => |branch| {
            try expression(visitor, branch.condition);
            try oneStatement(visitor, branch.then.*);
            if (branch.otherwise) |otherwise| try oneStatement(visitor, otherwise.*);
        },
        .loop => |loop| {
            try statements(visitor, loop.init);
            if (loop.condition) |condition| try expression(visitor, condition);
            try oneStatement(visitor, loop.body.*);
            try expressions(visitor, loop.update);
        },
        .labeled => |labeled| try oneStatement(visitor, labeled.body.*),
        .@"break", .@"continue" => {},
        .@"return" => |value| if (value) |returned| try expression(visitor, returned),
        .@"try" => |attempt| {
            try statements(visitor, attempt.body);
            for (attempt.catches) |clause| {
                try visitor.writes(clause.local);
                try statements(visitor, clause.body);
            }
            if (attempt.finally) |finally| try statements(visitor, finally);
        },
        .@"switch" => |choice| try switchParts(visitor, choice),
        .yield => |yielded| try expression(visitor, yielded.value),
    }
}

fn switchParts(visitor: anytype, choice: tir.Switch) Error!void {
    try expression(visitor, choice.selector);
    if (choice.subject) |subject| try visitor.writes(subject);
    if (choice.result) |result| try visitor.writes(result);
    for (choice.cases) |case| {
        for (case.labels) |label| switch (label) {
            .constant, .matches => |value| try expression(visitor, value),
            .type_test => |type_test| if (type_test.binding) |binding| try visitor.writes(binding),
            .default, .null, .int, .string => {},
        };
        if (case.guard) |guard| try expression(visitor, guard);
        try statements(visitor, case.body);
    }
}

fn expressions(visitor: anytype, list: []const *const tir.Expr) Error!void {
    for (list) |value| try expression(visitor, value);
}

fn targetParts(visitor: anytype, target: tir.Target) Error!void {
    switch (target) {
        .local => {},
        .static_field => |field| try visitor.readsStatic(field),
        .field => |access| try expression(visitor, access.object),
        .index => |index| {
            try expression(visitor, index.array);
            try expression(visitor, index.index);
        },
    }
}

fn runtimeType(visitor: anytype, runtime: tir.RuntimeType) Error!void {
    switch (runtime) {
        .fixed => {},
        .dynamic => |value| try expression(visitor, value),
        .instantiate => |instantiate| for (instantiate.args) |arg| try runtimeType(visitor, arg),
        .array => |element| try runtimeType(visitor, element.*),
    }
}

pub fn expression(visitor: anytype, value: *const tir.Expr) Error!void {
    try visitor.visit(value);
    switch (value.kind) {
        .constant, .local, .baked => {},
        .static_field => |field| try visitor.readsStatic(field),
        .field => |access| try expression(visitor, access.object),
        .index => |index| {
            try expression(visitor, index.array);
            try expression(visitor, index.index);
        },
        .array_length, .convert, .cast => |operand| try expression(visitor, operand),
        .unary => |unary| try expression(visitor, unary.operand),
        .binary => |binary| {
            try expression(visitor, binary.lhs);
            try expression(visitor, binary.rhs);
        },
        .logical => |logical| {
            try expression(visitor, logical.lhs);
            try expression(visitor, logical.rhs);
        },
        .concat, .array_literal => |parts| try expressions(visitor, parts),
        .conditional => |conditional| {
            try expression(visitor, conditional.condition);
            try expression(visitor, conditional.then);
            try expression(visitor, conditional.otherwise);
        },
        .assign => |assign| {
            try targetParts(visitor, assign.target);
            try expression(visitor, assign.value);
            if (assign.target == .local) try visitor.writes(assign.target.local);
        },
        .compound_assign => |compound| {
            if (compound.target == .local) try visitor.reads(compound.target.local, value.span);
            try targetParts(visitor, compound.target);
            try expression(visitor, compound.value);
        },
        .increment => |increment| {
            if (increment.target == .local) try visitor.reads(increment.target.local, value.span);
            try targetParts(visitor, increment.target);
        },
        .call => |invocation| {
            if (invocation.receiver) |receiver| try expression(visitor, receiver);
            try expressions(visitor, invocation.arguments);
            for (invocation.type_arguments) |argument| try runtimeType(visitor, argument);
        },
        .new_object => |new| {
            if (new.runtime) |runtime| try runtimeType(visitor, runtime);
            try expressions(visitor, new.arguments);
        },
        .new_array => |new| {
            if (new.element) |element| try runtimeType(visitor, element);
            try expressions(visitor, new.lengths);
        },
        .instanceof => |test_expr| {
            try expression(visitor, test_expr.operand);
            if (test_expr.runtime) |runtime| try runtimeType(visitor, runtime);
            if (test_expr.binding) |binding| try visitor.writes(binding);
        },
        .cast_runtime => |cast| {
            try expression(visitor, cast.operand);
            try runtimeType(visitor, cast.target);
        },
        .type_arg => |type_arg| try expression(visitor, type_arg.object),
        .class_literal => |runtime| try runtimeType(visitor, runtime),
        .switch_value => |choice| try switchParts(visitor, choice.*),
        .bind => |bind| {
            try expression(visitor, bind.value);
            try visitor.writes(bind.local);
        },
    }
}
