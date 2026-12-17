const std = @import("std");
const ast = @import("ast.zig");

const Writer = std.Io.Writer;
const Error = Writer.Error;

pub fn writeUnit(w: *Writer, unit: ast.CompilationUnit) Error!void {
    try w.writeAll("(unit");
    if (unit.package) |package| {
        try w.writeAll(" (package ");
        try writeQualifiedName(w, package.name);
        try w.writeByte(')');
    }
    for (unit.imports) |import| {
        try w.writeAll(" (import ");
        try w.writeAll(switch (import.kind) {
            .single => "",
            .static => "static ",
            .module => "module ",
        });
        try writeQualifiedName(w, import.name);
        if (import.on_demand) try w.writeAll(".*");
        try w.writeByte(')');
    }
    for (unit.members) |member| {
        try w.writeByte(' ');
        try writeMember(w, member);
    }
    try w.writeByte(')');
}

fn writeQualifiedName(w: *Writer, name: ast.QualifiedName) Error!void {
    for (name.parts, 0..) |part, i| {
        if (i > 0) try w.writeByte('.');
        try w.writeAll(part.text);
    }
}

fn writeModifiers(w: *Writer, modifiers: ast.Modifiers, comptime placement: enum { leading, trailing }) Error!void {
    inline for (comptime std.meta.fieldNames(ast.Modifiers.Flags)) |flag| {
        if (@field(modifiers.flags, flag)) {
            const word = if (comptime std.mem.eql(u8, flag, "non_sealed")) "non-sealed" else flag;
            try writePlaced(w, placement, word);
        }
    }
    for (modifiers.annotations) |annotation| {
        if (placement == .leading) try w.writeByte(' ');
        try writeAnnotation(w, annotation);
        if (placement == .trailing) try w.writeByte(' ');
    }
}

fn writePlaced(w: *Writer, comptime placement: anytype, word: []const u8) Error!void {
    if (placement == .leading) try w.writeByte(' ');
    try w.writeAll(word);
    if (placement == .trailing) try w.writeByte(' ');
}

fn writeAnnotation(w: *Writer, annotation: ast.Annotation) Error!void {
    try w.writeByte('@');
    try writeQualifiedName(w, annotation.name);
    switch (annotation.arguments) {
        .marker => {},
        .single => |value| {
            try w.writeByte('(');
            try writeElementValue(w, value);
            try w.writeByte(')');
        },
        .named => |pairs| {
            try w.writeByte('(');
            for (pairs, 0..) |pair, i| {
                if (i > 0) try w.writeByte(' ');
                try w.writeAll(pair.name.text);
                try w.writeByte('=');
                try writeElementValue(w, pair.value);
            }
            try w.writeByte(')');
        },
    }
}

fn writeElementValue(w: *Writer, value: ast.ElementValue) Error!void {
    switch (value) {
        .expr => |expr| try writeExpr(w, expr),
        .annotation => |annotation| try writeAnnotation(w, annotation.*),
        .array => |values| {
            try w.writeByte('{');
            for (values, 0..) |element, i| {
                if (i > 0) try w.writeByte(' ');
                try writeElementValue(w, element);
            }
            try w.writeByte('}');
        },
    }
}

fn writeMember(w: *Writer, member: ast.Member) Error!void {
    switch (member) {
        .field => |field| {
            try w.writeAll("(field");
            try writeModifiers(w, field.modifiers, .leading);
            try w.writeByte(' ');
            try writeType(w, field.type);
            try writeDeclarators(w, field.declarators);
            try w.writeByte(')');
        },
        .method => |method| {
            try w.writeAll("(method");
            try writeModifiers(w, method.modifiers, .leading);
            try writeTypeParams(w, method.type_params);
            try w.writeByte(' ');
            try writeType(w, method.return_type);
            try w.writeByte(' ');
            try w.writeAll(method.name.text);
            try writeParams(w, method.params);
            try writeTypeGroup(w, "throws", method.throws);
            if (method.default_value) |value| {
                try w.writeAll(" (default ");
                try writeElementValue(w, value);
                try w.writeByte(')');
            }
            if (method.body) |body| {
                try w.writeByte(' ');
                try writeBlock(w, body);
            }
            try w.writeByte(')');
        },
        .constructor => |constructor| {
            try w.writeAll("(constructor");
            try writeModifiers(w, constructor.modifiers, .leading);
            try writeTypeParams(w, constructor.type_params);
            try w.writeByte(' ');
            try w.writeAll(constructor.name.text);
            if (constructor.params) |params| try writeParams(w, params) else try w.writeAll(" compact");
            try writeTypeGroup(w, "throws", constructor.throws);
            try w.writeByte(' ');
            try writeBlock(w, constructor.body);
            try w.writeByte(')');
        },
        .initializer => |initializer| {
            try w.writeAll(if (initializer.static) "(static-init " else "(init ");
            try writeBlock(w, initializer.body);
            try w.writeByte(')');
        },
        .type => |decl| try writeTypeDecl(w, decl.*),
    }
}

fn writeTypeDecl(w: *Writer, decl: ast.TypeDecl) Error!void {
    try w.writeAll(switch (decl.kind) {
        .class => "(class",
        .interface => "(interface",
        .@"enum" => "(enum",
        .record => "(record",
        .annotation => "(@interface",
    });
    try writeModifiers(w, decl.modifiers, .leading);
    try w.writeByte(' ');
    try w.writeAll(decl.name.text);
    try writeTypeParams(w, decl.type_params);
    if (decl.components.len > 0) {
        try w.writeAll(" (components");
        for (decl.components) |component| {
            try w.writeByte(' ');
            try writeParam(w, component);
        }
        try w.writeByte(')');
    }
    try writeTypeGroup(w, "extends", decl.extends);
    try writeTypeGroup(w, "implements", decl.implements);
    try writeTypeGroup(w, "permits", decl.permits);
    if (decl.constants.len > 0) {
        try w.writeAll(" (constants");
        for (decl.constants) |constant| {
            try w.writeByte(' ');
            try writeEnumConstant(w, constant);
        }
        try w.writeByte(')');
    }
    for (decl.members) |member| {
        try w.writeByte(' ');
        try writeMember(w, member);
    }
    try w.writeByte(')');
}

fn writeEnumConstant(w: *Writer, constant: ast.EnumConstant) Error!void {
    const plain = constant.arguments == null and constant.body == null and constant.annotations.len == 0;
    if (plain) return w.writeAll(constant.name.text);
    try w.writeByte('(');
    for (constant.annotations) |annotation| {
        try writeAnnotation(w, annotation);
        try w.writeByte(' ');
    }
    try w.writeAll(constant.name.text);
    if (constant.arguments) |arguments| try writeExprList(w, arguments);
    if (constant.body) |members| try writeAnonymousBody(w, members);
    try w.writeByte(')');
}

fn writeAnonymousBody(w: *Writer, members: []const ast.Member) Error!void {
    try w.writeAll(" (body");
    for (members) |member| {
        try w.writeByte(' ');
        try writeMember(w, member);
    }
    try w.writeByte(')');
}

fn writeTypeParams(w: *Writer, params: []const ast.TypeParam) Error!void {
    if (params.len == 0) return;
    try w.writeAll(" (type-params");
    for (params) |param| {
        try w.writeByte(' ');
        try w.writeAll(param.name.text);
        for (param.bounds, 0..) |bound, i| {
            try w.writeByte(if (i == 0) ':' else '&');
            try writeType(w, bound);
        }
    }
    try w.writeByte(')');
}

fn writeTypeGroup(w: *Writer, head: []const u8, types: []const ast.Type) Error!void {
    if (types.len == 0) return;
    try w.writeAll(" (");
    try w.writeAll(head);
    for (types) |each| {
        try w.writeByte(' ');
        try writeType(w, each);
    }
    try w.writeByte(')');
}

fn writeParams(w: *Writer, params: []const ast.Param) Error!void {
    try w.writeAll(" (params");
    for (params) |param| {
        try w.writeByte(' ');
        try writeParam(w, param);
    }
    try w.writeByte(')');
}

fn writeParam(w: *Writer, param: ast.Param) Error!void {
    try w.writeByte('(');
    try writeModifiers(w, param.modifiers, .trailing);
    try writeType(w, param.type);
    if (param.variadic) try w.writeAll("...");
    try w.writeByte(' ');
    try w.writeAll(param.name.text);
    try w.writeByte(')');
}

fn writeDeclarators(w: *Writer, declarators: []const ast.Declarator) Error!void {
    for (declarators) |declarator| {
        try w.writeByte(' ');
        const plain = declarator.init == null and declarator.dims == 0;
        if (plain) {
            try w.writeAll(declarator.name.text);
            continue;
        }
        try w.writeByte('(');
        try w.writeAll(declarator.name.text);
        for (0..declarator.dims) |_| try w.writeAll("[]");
        if (declarator.init) |init| {
            try w.writeAll(" = ");
            try writeExpr(w, init);
        }
        try w.writeByte(')');
    }
}

pub fn writeType(w: *Writer, value: ast.Type) Error!void {
    switch (value.kind) {
        .primitive => |primitive| try w.writeAll(@tagName(primitive)),
        .named => |segments| for (segments, 0..) |segment, i| {
            if (i > 0) try w.writeByte('.');
            try w.writeAll(segment.name.text);
            if (segment.arguments) |arguments| try writeTypeArguments(w, arguments);
        },
        .array => |element| {
            try writeType(w, element.*);
            try w.writeAll("[]");
        },
        .wildcard => |bound| {
            try w.writeByte('?');
            if (bound) |b| {
                try w.writeAll(if (b.kind == .extends) " extends " else " super ");
                try writeType(w, b.type.*);
            }
        },
        .capture => |name| {
            try w.writeAll("var ");
            try w.writeAll(name.text);
        },
        .annotated => |annotated| {
            for (annotated.annotations) |annotation| {
                try writeAnnotation(w, annotation);
                try w.writeByte(' ');
            }
            try writeType(w, annotated.type.*);
        },
    }
}

fn writeTypeArguments(w: *Writer, arguments: []const ast.Type) Error!void {
    try w.writeByte('<');
    for (arguments, 0..) |argument, i| {
        if (i > 0) try w.writeByte(',');
        try writeType(w, argument);
    }
    try w.writeByte('>');
}

fn writeBlock(w: *Writer, block: ast.Block) Error!void {
    try w.writeAll("(block");
    try writeStatements(w, block.statements);
    try w.writeByte(')');
}

fn writeStatements(w: *Writer, statements: []const ast.Stmt) Error!void {
    for (statements) |statement| {
        try w.writeByte(' ');
        try writeStmt(w, statement);
    }
}

fn writeStmt(w: *Writer, statement: ast.Stmt) Error!void {
    switch (statement.kind) {
        .block => |block| try writeBlock(w, block),
        .local => |local| try writeLocal(w, local),
        .@"comptime" => |inner| {
            try w.writeAll("(comptime ");
            try writeStmt(w, inner.*);
            try w.writeByte(')');
        },
        .local_type => |decl| try writeTypeDecl(w, decl.*),
        .expr => |expr| try writeExpr(w, expr),
        .@"if" => |branch| {
            try w.writeAll("(if ");
            try writeExpr(w, branch.condition);
            try w.writeByte(' ');
            try writeStmt(w, branch.then.*);
            if (branch.otherwise) |otherwise| {
                try w.writeByte(' ');
                try writeStmt(w, otherwise.*);
            }
            try w.writeByte(')');
        },
        .@"while" => |loop| {
            try w.writeAll("(while ");
            try writeExpr(w, loop.condition);
            try w.writeByte(' ');
            try writeStmt(w, loop.body.*);
            try w.writeByte(')');
        },
        .do_while => |loop| {
            try w.writeAll("(do ");
            try writeStmt(w, loop.body.*);
            try w.writeByte(' ');
            try writeExpr(w, loop.condition);
            try w.writeByte(')');
        },
        .@"for" => |loop| {
            try w.writeAll("(for (");
            for (loop.init, 0..) |init, i| {
                if (i > 0) try w.writeByte(' ');
                try writeStmt(w, init);
            }
            try w.writeAll(") ");
            if (loop.condition) |condition| try writeExpr(w, condition) else try w.writeByte('_');
            try w.writeAll(" (");
            for (loop.update, 0..) |update, i| {
                if (i > 0) try w.writeByte(' ');
                try writeExpr(w, update);
            }
            try w.writeAll(") ");
            try writeStmt(w, loop.body.*);
            try w.writeByte(')');
        },
        .for_each => |loop| {
            try w.writeAll("(for-each ");
            try writeModifiers(w, loop.modifiers, .trailing);
            try writeType(w, loop.type);
            try w.writeByte(' ');
            try w.writeAll(loop.name.text);
            try w.writeByte(' ');
            try writeExpr(w, loop.iterable);
            try w.writeByte(' ');
            try writeStmt(w, loop.body.*);
            try w.writeByte(')');
        },
        .@"return" => |value| try writeKeywordExpr(w, "return", value),
        .@"break" => |label| try writeKeywordLabel(w, "break", label),
        .@"continue" => |label| try writeKeywordLabel(w, "continue", label),
        .throw => |value| try writeKeywordExpr(w, "throw", value),
        .yield => |value| try writeKeywordExpr(w, "yield", value),
        .labeled => |labeled| {
            try w.writeAll("(label ");
            try w.writeAll(labeled.label.text);
            try w.writeByte(' ');
            try writeStmt(w, labeled.body.*);
            try w.writeByte(')');
        },
        .@"switch" => |switch_| try writeSwitch(w, switch_),
        .@"try" => |try_| try writeTry(w, try_),
        .synchronized => |sync| {
            try w.writeAll("(synchronized ");
            try writeExpr(w, sync.lock);
            try w.writeByte(' ');
            try writeBlock(w, sync.body);
            try w.writeByte(')');
        },
        .assert => |assert| {
            try w.writeAll("(assert ");
            try writeExpr(w, assert.condition);
            if (assert.message) |message| {
                try w.writeByte(' ');
                try writeExpr(w, message);
            }
            try w.writeByte(')');
        },
        .empty => try w.writeAll("(empty)"),
        .invalid => try w.writeAll("(invalid)"),
    }
}

fn writeLocal(w: *Writer, local: ast.Local) Error!void {
    try w.writeAll("(local");
    try writeModifiers(w, local.modifiers, .leading);
    try w.writeByte(' ');
    try writeType(w, local.type);
    try writeDeclarators(w, local.declarators);
    try w.writeByte(')');
}

fn writeKeywordExpr(w: *Writer, keyword: []const u8, value: ?*const ast.Expr) Error!void {
    try w.writeByte('(');
    try w.writeAll(keyword);
    if (value) |expr| {
        try w.writeByte(' ');
        try writeExpr(w, expr);
    }
    try w.writeByte(')');
}

fn writeKeywordLabel(w: *Writer, keyword: []const u8, label: ?ast.Name) Error!void {
    try w.writeByte('(');
    try w.writeAll(keyword);
    if (label) |name| {
        try w.writeByte(' ');
        try w.writeAll(name.text);
    }
    try w.writeByte(')');
}

fn writeSwitch(w: *Writer, switch_: ast.Switch) Error!void {
    try w.writeAll("(switch ");
    try writeExpr(w, switch_.selector);
    for (switch_.cases) |case| {
        try w.writeAll(" (case");
        for (case.labels) |label| {
            try w.writeByte(' ');
            switch (label) {
                .default => try w.writeAll("default"),
                .expr => |expr| try writeExpr(w, expr),
                .pattern => |pattern| try writePattern(w, pattern),
                .type => |label_type| try writeType(w, label_type),
            }
        }
        if (case.guard) |guard| {
            try w.writeAll(" (when ");
            try writeExpr(w, guard);
            try w.writeByte(')');
        }
        try w.writeAll(if (case.arrow) " ->" else " :");
        try writeStatements(w, case.body);
        try w.writeByte(')');
    }
    try w.writeByte(')');
}

fn writeTry(w: *Writer, try_: ast.Try) Error!void {
    try w.writeAll("(try");
    if (try_.resources.len > 0) {
        try w.writeAll(" (resources");
        for (try_.resources) |resource| {
            try w.writeByte(' ');
            switch (resource) {
                .declaration => |declaration| {
                    try w.writeByte('(');
                    try writeModifiers(w, declaration.modifiers, .trailing);
                    try writeType(w, declaration.type);
                    try w.writeByte(' ');
                    try w.writeAll(declaration.name.text);
                    try w.writeAll(" = ");
                    try writeExpr(w, declaration.init);
                    try w.writeByte(')');
                },
                .expr => |expr| try writeExpr(w, expr),
            }
        }
        try w.writeByte(')');
    }
    try w.writeByte(' ');
    try writeBlock(w, try_.body);
    for (try_.catches) |catch_| {
        try w.writeAll(" (catch (");
        try writeModifiers(w, catch_.modifiers, .trailing);
        for (catch_.types, 0..) |caught, i| {
            if (i > 0) try w.writeByte('|');
            try writeType(w, caught);
        }
        try w.writeByte(' ');
        try w.writeAll(catch_.name.text);
        try w.writeAll(") ");
        try writeBlock(w, catch_.body);
        try w.writeByte(')');
    }
    if (try_.finally) |finally| {
        try w.writeAll(" (finally ");
        try writeBlock(w, finally);
        try w.writeByte(')');
    }
    try w.writeByte(')');
}

fn writePattern(w: *Writer, pattern: ast.Pattern) Error!void {
    switch (pattern.kind) {
        .any => try w.writeByte('_'),
        .binding => |binding| {
            try w.writeByte('(');
            try writeModifiers(w, binding.modifiers, .trailing);
            try writeType(w, binding.type);
            try w.writeByte(' ');
            try w.writeAll(binding.name.text);
            try w.writeByte(')');
        },
        .record => |record| {
            try w.writeAll("(deconstruct ");
            try writeType(w, record.type);
            for (record.components) |component| {
                try w.writeByte(' ');
                try writePattern(w, component);
            }
            try w.writeByte(')');
        },
    }
}

fn writeExprList(w: *Writer, exprs: []const *const ast.Expr) Error!void {
    for (exprs) |expr| {
        try w.writeByte(' ');
        try writeExpr(w, expr);
    }
}

pub fn writeExpr(w: *Writer, expr: *const ast.Expr) Error!void {
    switch (expr.kind) {
        .literal => |literal| try w.writeAll(literal.text),
        .name => |name| try w.writeAll(name.text),
        .field => |access| {
            try writeExpr(w, access.target);
            try w.writeByte('.');
            try w.writeAll(access.name.text);
        },
        .index => |index| {
            try w.writeAll("([] ");
            try writeExpr(w, index.target);
            try w.writeByte(' ');
            try writeExpr(w, index.index);
            try w.writeByte(')');
        },
        .call => |call| {
            try w.writeAll("(call ");
            if (call.target) |target| {
                try writeExpr(w, target);
                try w.writeByte('.');
            }
            if (call.type_arguments.len > 0) try writeTypeArguments(w, call.type_arguments);
            try w.writeAll(call.name.text);
            try writeExprList(w, call.arguments);
            try w.writeByte(')');
        },
        .constructor_call => |call| {
            try w.writeAll(if (call.kind == .this) "(this-call" else "(super-call");
            if (call.qualifier) |qualifier| {
                try w.writeAll(" (outer ");
                try writeExpr(w, qualifier);
                try w.writeByte(')');
            }
            try writeExprList(w, call.arguments);
            try w.writeByte(')');
        },
        .new => |new| {
            try w.writeAll("(new ");
            if (new.outer) |outer| {
                try writeExpr(w, outer);
                try w.writeByte('.');
            }
            try writeType(w, new.type);
            try writeExprList(w, new.arguments);
            if (new.body) |members| try writeAnonymousBody(w, members);
            try w.writeByte(')');
        },
        .new_array => |new| {
            try w.writeAll("(new-array ");
            try writeType(w, new.element);
            for (new.dimensions) |dimension| {
                try w.writeAll(" [");
                try writeExpr(w, dimension);
                try w.writeByte(']');
            }
            for (0..new.extra_dimensions) |_| try w.writeAll(" []");
            if (new.initializer) |elements| {
                try w.writeByte(' ');
                try writeArrayInitializer(w, elements);
            }
            try w.writeByte(')');
        },
        .array_initializer => |elements| try writeArrayInitializer(w, elements),
        .unary => |unary| {
            try w.writeByte('(');
            try w.writeAll(unarySymbol(unary.op));
            try w.writeByte(' ');
            try writeExpr(w, unary.operand);
            try w.writeByte(')');
        },
        .binary => |binary| {
            try w.writeByte('(');
            try w.writeAll(binarySymbol(binary.op));
            try w.writeByte(' ');
            try writeExpr(w, binary.lhs);
            try w.writeByte(' ');
            try writeExpr(w, binary.rhs);
            try w.writeByte(')');
        },
        .assign => |assign| {
            try w.writeByte('(');
            try w.writeAll(assignSymbol(assign.op));
            try w.writeByte(' ');
            try writeExpr(w, assign.target);
            try w.writeByte(' ');
            try writeExpr(w, assign.value);
            try w.writeByte(')');
        },
        .conditional => |conditional| {
            try w.writeAll("(? ");
            try writeExpr(w, conditional.condition);
            try w.writeByte(' ');
            try writeExpr(w, conditional.then);
            try w.writeByte(' ');
            try writeExpr(w, conditional.otherwise);
            try w.writeByte(')');
        },
        .cast => |cast| {
            try w.writeAll("(cast ");
            for (cast.types, 0..) |cast_type, i| {
                if (i > 0) try w.writeByte('&');
                try writeType(w, cast_type);
            }
            try w.writeByte(' ');
            try writeExpr(w, cast.operand);
            try w.writeByte(')');
        },
        .instanceof => |instanceof| {
            try w.writeAll("(instanceof ");
            try writeExpr(w, instanceof.operand);
            try w.writeByte(' ');
            switch (instanceof.target) {
                .type => |target_type| try writeType(w, target_type),
                .pattern => |pattern| try writePattern(w, pattern),
            }
            try w.writeByte(')');
        },
        .@"comptime" => |inner| {
            try w.writeAll("(comptime ");
            try writeExpr(w, inner);
            try w.writeByte(')');
        },
        .lambda => |lambda| {
            try w.writeAll("(lambda (");
            switch (lambda.params) {
                .inferred => |names| for (names, 0..) |name, i| {
                    if (i > 0) try w.writeByte(' ');
                    try w.writeAll(name.text);
                },
                .typed => |params| for (params, 0..) |param, i| {
                    if (i > 0) try w.writeByte(' ');
                    try writeParam(w, param);
                },
            }
            try w.writeAll(") ");
            switch (lambda.body) {
                .expr => |body| try writeExpr(w, body),
                .block => |body| try writeBlock(w, body),
            }
            try w.writeByte(')');
        },
        .method_ref => |method_ref| {
            try w.writeAll("(:: ");
            switch (method_ref.target) {
                .expr => |target| try writeExpr(w, target),
                .type => |target| try writeType(w, target),
            }
            try w.writeByte(' ');
            if (method_ref.type_arguments.len > 0) try writeTypeArguments(w, method_ref.type_arguments);
            try w.writeAll(method_ref.name.text);
            try w.writeByte(')');
        },
        .@"switch" => |switch_| try writeSwitch(w, switch_),
        .this => |qualifier| try writeQualified(w, qualifier, "this"),
        .super => |qualifier| try writeQualified(w, qualifier, "super"),
        .class_literal => |class_type| {
            try writeType(w, class_type);
            try w.writeAll(".class");
        },
        .invalid => try w.writeAll("(invalid)"),
    }
}

fn writeQualified(w: *Writer, qualifier: ?*const ast.Expr, keyword: []const u8) Error!void {
    if (qualifier) |outer| {
        try writeExpr(w, outer);
        try w.writeByte('.');
    }
    try w.writeAll(keyword);
}

fn writeArrayInitializer(w: *Writer, elements: []const *const ast.Expr) Error!void {
    try w.writeByte('{');
    for (elements, 0..) |element, i| {
        if (i > 0) try w.writeByte(' ');
        try writeExpr(w, element);
    }
    try w.writeByte('}');
}

fn unarySymbol(op: ast.Expr.UnaryOp) []const u8 {
    return switch (op) {
        .plus => "+",
        .negate => "-",
        .not => "!",
        .complement => "~",
        .pre_increment => "++",
        .pre_decrement => "--",
        .post_increment => "post++",
        .post_decrement => "post--",
    };
}

fn binarySymbol(op: ast.Expr.BinaryOp) []const u8 {
    return switch (op) {
        .logical_or => "||",
        .logical_and => "&&",
        .bit_or => "|",
        .bit_xor => "^",
        .bit_and => "&",
        .equal => "==",
        .not_equal => "!=",
        .less => "<",
        .greater => ">",
        .less_equal => "<=",
        .greater_equal => ">=",
        .shift_left => "<<",
        .shift_right => ">>",
        .unsigned_shift_right => ">>>",
        .add => "+",
        .subtract => "-",
        .multiply => "*",
        .divide => "/",
        .remainder => "%",
    };
}

fn assignSymbol(op: ast.Expr.AssignOp) []const u8 {
    return switch (op) {
        .assign => "=",
        .add => "+=",
        .subtract => "-=",
        .multiply => "*=",
        .divide => "/=",
        .remainder => "%=",
        .bit_and => "&=",
        .bit_or => "|=",
        .bit_xor => "^=",
        .shift_left => "<<=",
        .shift_right => ">>=",
        .unsigned_shift_right => ">>>=",
    };
}
