const std = @import("std");
const ast = @import("ast.zig");
const lexer = @import("lexer.zig");

const Allocator = std.mem.Allocator;
const Token = lexer.Token;
const Tag = Token.Tag;

pub const Diagnostic = struct {
    message: []const u8,
    span: ast.Span,
};

pub const Result = struct {
    unit: ast.CompilationUnit,
    diagnostics: []const Diagnostic,
};

pub fn parse(arena: Allocator, source: []const u8) Allocator.Error!Result {
    var parser: Parser = .{
        .arena = arena,
        .source = source,
        .tokens = try lexer.tokenize(arena, source),
        .index = 0,
        .diagnostics = .empty,
    };
    const unit = try parser.parseCompilationUnit();
    return .{ .unit = unit, .diagnostics = parser.diagnostics.items };
}

const Error = error{ ParseError, OutOfMemory };

const GreaterKind = enum {
    greater,
    greater_equal,
    shift_right,
    shift_right_equal,
    unsigned_shift_right,
    unsigned_shift_right_equal,
};

const GreaterSequence = struct {
    kind: GreaterKind,
    tokens: u32,
};

const BinaryOperator = struct {
    op: ?ast.Expr.BinaryOp,
    precedence: u8,
    tokens: u32,
};

const AssignOperator = struct {
    op: ast.Expr.AssignOp,
    tokens: u32,
};

const Mark = struct {
    index: u32,
    diagnostics: usize,
};

const Parser = struct {
    arena: Allocator,
    source: []const u8,
    tokens: []const Token,
    index: u32,
    diagnostics: std.ArrayList(Diagnostic),
    case_arrow: ?u32 = null,
    type_labels: bool = false,
    in_type_label: bool = false,

    fn peekToken(p: *const Parser, offset: u32) Token {
        const last: u32 = @intCast(p.tokens.len - 1);
        return p.tokens[@min(p.index + offset, last)];
    }

    fn peek(p: *const Parser, offset: u32) Tag {
        return p.peekToken(offset).tag;
    }

    fn peekText(p: *const Parser, offset: u32) []const u8 {
        return p.peekToken(offset).text(p.source);
    }

    fn isIdentifier(p: *const Parser, offset: u32, text: []const u8) bool {
        return p.peek(offset) == .identifier and std.mem.eql(u8, p.peekText(offset), text);
    }

    fn adjacent(p: *const Parser, offset: u32) bool {
        return p.peekToken(offset).loc.end == p.peekToken(offset + 1).loc.start;
    }

    fn advance(p: *Parser) Token {
        const token = p.tokens[p.index];
        if (token.tag != .eof) p.index += 1;
        return token;
    }

    fn accept(p: *Parser, tag: Tag) ?Token {
        return if (p.peek(0) == tag) p.advance() else null;
    }

    fn expect(p: *Parser, tag: Tag) Error!Token {
        return p.accept(tag) orelse return p.failExpected(Token.describe(tag));
    }

    fn report(p: *Parser, message: []const u8, span: ast.Span) Allocator.Error!void {
        try p.diagnostics.append(p.arena, .{ .message = message, .span = span });
    }

    fn fail(p: *Parser, message: []const u8, span: ast.Span) Error {
        try p.report(message, span);
        return error.ParseError;
    }

    fn failExpected(p: *Parser, what: []const u8) Error {
        const found = p.peekToken(0);
        const message = try std.fmt.allocPrint(p.arena, "expected {s}, found {s}", .{ what, Token.describe(found.tag) });
        return p.fail(message, spanOf(found));
    }

    fn spanFrom(p: *const Parser, start: u32) ast.Span {
        const first = p.tokens[start].loc.start;
        const end = if (p.index > start) p.tokens[p.index - 1].loc.end else first;
        return .{ .start = first, .end = end };
    }

    fn create(p: *Parser, value: anytype) Error!*const @TypeOf(value) {
        const pointer = try p.arena.create(@TypeOf(value));
        pointer.* = value;
        return pointer;
    }

    fn makeExpr(p: *Parser, start: u32, kind: ast.Expr.Kind) Error!*const ast.Expr {
        return p.create(ast.Expr{ .span = p.spanFrom(start), .kind = kind });
    }

    fn one(p: *Parser, comptime T: type, value: T) Error![]const T {
        return p.arena.dupe(T, &[_]T{value});
    }

    fn mark(p: *const Parser) Mark {
        return .{ .index = p.index, .diagnostics = p.diagnostics.items.len };
    }

    fn rewind(p: *Parser, to: Mark) void {
        p.index = to.index;
        p.diagnostics.shrinkRetainingCapacity(to.diagnostics);
    }

    fn attempt(p: *Parser, comptime T: type, comptime f: fn (*Parser) Error!T) Allocator.Error!?T {
        const saved = p.mark();
        if (f(p)) |value| return value else |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.ParseError => {
                p.rewind(saved);
                return null;
            },
        }
    }

    fn recover(p: *Parser, comptime f: anytype, args: anytype) Allocator.Error!?Payload(f) {
        const start = p.index;
        if (@call(.auto, f, .{p} ++ args)) |value| return value else |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.ParseError => {
                p.skipPast(start);
                return null;
            },
        }
    }

    fn skipPast(p: *Parser, start: u32) void {
        if (p.index == start and p.peek(0) != .r_brace) _ = p.advance();
        var depth: u32 = 0;
        while (true) switch (p.peek(0)) {
            .eof => return,
            .l_brace => {
                depth += 1;
                _ = p.advance();
            },
            .r_brace => {
                if (depth == 0) return;
                depth -= 1;
                _ = p.advance();
                if (depth == 0) return;
            },
            .semicolon => {
                _ = p.advance();
                if (depth == 0) return;
            },
            else => _ = p.advance(),
        };
    }

    fn parseCompilationUnit(p: *Parser) Allocator.Error!ast.CompilationUnit {
        const package = (try p.recover(parsePackageDeclaration, .{})) orelse null;
        var imports: std.ArrayList(ast.Import) = .empty;
        while (p.peek(0) == .keyword_import or p.peek(0) == .semicolon) {
            if (p.accept(.semicolon) != null) continue;
            if (try p.recover(parseImport, .{})) |import| try imports.append(p.arena, import);
        }
        var members: std.ArrayList(ast.Member) = .empty;
        while (p.peek(0) != .eof) {
            if (p.accept(.semicolon) != null) continue;
            if (p.peek(0) == .r_brace) {
                try p.report("unexpected '}'", spanOf(p.advance()));
                continue;
            }
            if (try p.recover(parseMember, .{@as(?[]const u8, null)})) |member| try members.append(p.arena, member);
        }
        return .{ .package = package, .imports = imports.items, .members = members.items };
    }

    fn parsePackageDeclaration(p: *Parser) Error!?ast.Package {
        const saved = p.mark();
        const annotations = try p.parseAnnotations();
        if (p.accept(.keyword_package) == null) {
            p.rewind(saved);
            return null;
        }
        const package_name = try p.parseQualifiedName();
        _ = try p.expect(.semicolon);
        return .{ .annotations = annotations, .name = package_name };
    }

    fn parseImport(p: *Parser) Error!ast.Import {
        const start = p.index;
        _ = try p.expect(.keyword_import);
        const kind: ast.Import.Kind = if (p.accept(.keyword_static) != null)
            .static
        else if (p.isIdentifier(0, "module") and p.peek(1) == .identifier) blk: {
            _ = p.advance();
            break :blk .module;
        } else .single;
        const name_start = p.index;
        var parts: std.ArrayList(ast.Name) = .empty;
        try parts.append(p.arena, try p.parseName());
        var on_demand = false;
        while (p.accept(.period) != null) {
            if (p.accept(.asterisk) != null) {
                on_demand = true;
                break;
            }
            try parts.append(p.arena, try p.parseName());
        }
        const qualified: ast.QualifiedName = .{ .parts = parts.items, .span = p.spanFrom(name_start) };
        _ = try p.expect(.semicolon);
        return .{ .kind = kind, .name = qualified, .on_demand = on_demand, .span = p.spanFrom(start) };
    }

    fn parseName(p: *Parser) Error!ast.Name {
        return p.nameOf(try p.expect(.identifier));
    }

    fn parseBindingName(p: *Parser) Error!ast.Name {
        if (p.accept(.underscore)) |token| return p.nameOf(token);
        return p.parseName();
    }

    fn nameOf(p: *const Parser, token: Token) ast.Name {
        return .{ .text = token.text(p.source), .span = spanOf(token) };
    }

    fn parseQualifiedName(p: *Parser) Error!ast.QualifiedName {
        const start = p.index;
        var parts: std.ArrayList(ast.Name) = .empty;
        try parts.append(p.arena, try p.parseName());
        while (p.peek(0) == .period and p.peek(1) == .identifier) {
            _ = p.advance();
            try parts.append(p.arena, try p.parseName());
        }
        return .{ .parts = parts.items, .span = p.spanFrom(start) };
    }

    fn parseModifiers(p: *Parser) Error!ast.Modifiers {
        var flags: ast.Modifiers.Flags = .{};
        var annotations: std.ArrayList(ast.Annotation) = .empty;
        while (true) {
            switch (p.peek(0)) {
                .at => {
                    if (p.peek(1) == .keyword_interface) break;
                    try annotations.append(p.arena, try p.parseAnnotation());
                    continue;
                },
                .keyword_public => flags.public = true,
                .keyword_protected => flags.protected = true,
                .keyword_private => flags.private = true,
                .keyword_static => flags.static = true,
                .keyword_final => flags.final = true,
                .keyword_abstract => flags.abstract = true,
                .keyword_native => flags.native = true,
                .keyword_synchronized => flags.synchronized = true,
                .keyword_transient => flags.transient = true,
                .keyword_volatile => flags.@"volatile" = true,
                .keyword_strictfp => flags.strictfp = true,
                .keyword_default => {
                    if (p.peek(1) == .colon or p.peek(1) == .arrow) break;
                    flags.default = true;
                },
                .identifier => {
                    if (p.isIdentifier(0, "sealed") and startsDeclarationKeyword(p.peek(1))) {
                        flags.sealed = true;
                    } else if (p.isNonSealed()) {
                        flags.non_sealed = true;
                        p.index += 2;
                    } else if (p.startsComptimeModifier()) {
                        flags.@"comptime" = true;
                    } else break;
                },
                else => break,
            }
            _ = p.advance();
        }
        return .{ .flags = flags, .annotations = annotations.items };
    }

    fn startsComptimeModifier(p: *const Parser) bool {
        if (!p.isIdentifier(0, "comptime")) return false;
        return switch (p.peek(1)) {
            .keyword_final, .keyword_static => true,
            .identifier => switch (p.peek(2)) {
                .identifier, .less, .period, .l_bracket => true,
                else => false,
            },
            else => primitiveOf(p.peek(1)) != null,
        };
    }

    fn isNonSealed(p: *const Parser) bool {
        return p.isIdentifier(0, "non") and p.peek(1) == .minus and p.isIdentifier(2, "sealed") and
            p.adjacent(0) and p.adjacent(1);
    }

    fn parseAnnotations(p: *Parser) Error![]const ast.Annotation {
        var annotations: std.ArrayList(ast.Annotation) = .empty;
        while (p.peek(0) == .at and p.peek(1) != .keyword_interface) {
            try annotations.append(p.arena, try p.parseAnnotation());
        }
        return annotations.items;
    }

    fn parseAnnotation(p: *Parser) Error!ast.Annotation {
        const start = p.index;
        _ = try p.expect(.at);
        const annotation_name = try p.parseQualifiedName();
        const arguments: ast.Annotation.Arguments = if (p.accept(.l_paren) != null) try p.parseAnnotationArguments() else .marker;
        return .{ .name = annotation_name, .arguments = arguments, .span = p.spanFrom(start) };
    }

    fn parseAnnotationArguments(p: *Parser) Error!ast.Annotation.Arguments {
        if (p.accept(.r_paren) != null) return .marker;
        if (p.peek(0) == .identifier and p.peek(1) == .equal) {
            var pairs: std.ArrayList(ast.Annotation.Pair) = .empty;
            while (true) {
                const key = try p.parseName();
                _ = try p.expect(.equal);
                try pairs.append(p.arena, .{ .name = key, .value = try p.parseElementValue() });
                if (p.accept(.comma) == null) break;
            }
            _ = try p.expect(.r_paren);
            return .{ .named = pairs.items };
        }
        const value = try p.parseElementValue();
        _ = try p.expect(.r_paren);
        return .{ .single = value };
    }

    fn parseElementValue(p: *Parser) Error!ast.ElementValue {
        switch (p.peek(0)) {
            .at => return .{ .annotation = try p.create(try p.parseAnnotation()) },
            .l_brace => {
                _ = p.advance();
                var values: std.ArrayList(ast.ElementValue) = .empty;
                while (p.peek(0) != .r_brace) {
                    try values.append(p.arena, try p.parseElementValue());
                    if (p.accept(.comma) == null) break;
                }
                _ = try p.expect(.r_brace);
                return .{ .array = values.items };
            },
            else => return .{ .expr = try p.parseConditional() },
        }
    }

    fn startsTypeDeclaration(p: *const Parser) bool {
        return switch (p.peek(0)) {
            .keyword_class, .keyword_interface, .keyword_enum => true,
            .at => p.peek(1) == .keyword_interface,
            .identifier => p.startsRecord(),
            else => false,
        };
    }

    fn startsRecord(p: *const Parser) bool {
        return p.isIdentifier(0, "record") and p.peek(1) == .identifier and
            (p.peek(2) == .l_paren or p.peek(2) == .less);
    }

    fn parseTypeDeclaration(p: *Parser, start: u32, modifiers: ast.Modifiers) Error!*const ast.TypeDecl {
        const kind: ast.TypeDecl.Kind = switch (p.peek(0)) {
            .keyword_class => .class,
            .keyword_interface => .interface,
            .keyword_enum => .@"enum",
            .at => blk: {
                _ = p.advance();
                break :blk .annotation;
            },
            else => .record,
        };
        _ = p.advance();
        const type_name = try p.parseName();
        const type_params: []const ast.TypeParam = if (p.peek(0) == .less) try p.parseTypeParameters() else &.{};
        const components: []const ast.Param = if (kind == .record) try p.parseFormalParameters() else &.{};
        var extends: []const ast.Type = &.{};
        var implements: []const ast.Type = &.{};
        var permits: []const ast.Type = &.{};
        while (true) {
            if (p.accept(.keyword_extends) != null) {
                extends = try p.parseTypeList();
            } else if (p.accept(.keyword_implements) != null) {
                implements = try p.parseTypeList();
            } else if (p.isIdentifier(0, "permits")) {
                _ = p.advance();
                permits = try p.parseTypeList();
            } else break;
        }
        _ = try p.expect(.l_brace);
        const constants: []const ast.EnumConstant = if (kind == .@"enum") try p.parseEnumConstants() else &.{};
        const members = try p.parseMembersUntilBrace(type_name.text);
        _ = try p.expect(.r_brace);
        return p.create(ast.TypeDecl{
            .kind = kind,
            .modifiers = modifiers,
            .name = type_name,
            .type_params = type_params,
            .components = components,
            .extends = extends,
            .implements = implements,
            .permits = permits,
            .constants = constants,
            .members = members,
            .span = p.spanFrom(start),
        });
    }

    fn parseEnumConstants(p: *Parser) Error![]const ast.EnumConstant {
        var constants: std.ArrayList(ast.EnumConstant) = .empty;
        while (p.peek(0) == .identifier or p.peek(0) == .at) {
            const start = p.index;
            const annotations = try p.parseAnnotations();
            const constant_name = try p.parseName();
            const arguments: ?[]const *const ast.Expr = if (p.peek(0) == .l_paren) try p.parseArguments() else null;
            const constant_body: ?[]const ast.Member = if (p.peek(0) == .l_brace) try p.parseClassBody(null) else null;
            try constants.append(p.arena, .{
                .annotations = annotations,
                .name = constant_name,
                .arguments = arguments,
                .body = constant_body,
                .span = p.spanFrom(start),
            });
            if (p.accept(.comma) == null) break;
        }
        _ = p.accept(.semicolon);
        return constants.items;
    }

    fn parseClassBody(p: *Parser, type_name: ?[]const u8) Error![]const ast.Member {
        _ = try p.expect(.l_brace);
        const members = try p.parseMembersUntilBrace(type_name);
        _ = try p.expect(.r_brace);
        return members;
    }

    fn parseMembersUntilBrace(p: *Parser, type_name: ?[]const u8) Allocator.Error![]const ast.Member {
        var members: std.ArrayList(ast.Member) = .empty;
        while (p.peek(0) != .r_brace and p.peek(0) != .eof) {
            if (p.accept(.semicolon) != null) continue;
            if (try p.recover(parseMember, .{type_name})) |member| try members.append(p.arena, member);
        }
        return members.items;
    }

    fn parseMember(p: *Parser, type_name: ?[]const u8) Error!ast.Member {
        const start = p.index;
        if (p.peek(0) == .l_brace) return .{ .initializer = .{ .static = false, .body = try p.parseBlock() } };
        if (p.peek(0) == .keyword_static and p.peek(1) == .l_brace) {
            _ = p.advance();
            return .{ .initializer = .{ .static = true, .body = try p.parseBlock() } };
        }
        const modifiers = try p.parseModifiers();
        if (p.startsTypeDeclaration()) return .{ .type = try p.parseTypeDeclaration(start, modifiers) };
        const type_params: []const ast.TypeParam = if (p.peek(0) == .less) try p.parseTypeParameters() else &.{};
        if (type_name) |enclosing| {
            const names_constructor = p.peek(0) == .identifier and std.mem.eql(u8, p.peekText(0), enclosing) and
                (p.peek(1) == .l_paren or p.peek(1) == .l_brace);
            if (names_constructor) return .{ .constructor = try p.parseConstructorRest(start, modifiers, type_params) };
        }
        const member_type = try p.parseType();
        const member_name = try p.parseName();
        if (p.peek(0) == .l_paren) return .{ .method = try p.parseMethodRest(start, modifiers, type_params, member_type, member_name) };
        const declarators = try p.parseDeclaratorsFrom(member_name);
        _ = try p.expect(.semicolon);
        return .{ .field = .{
            .modifiers = modifiers,
            .type = member_type,
            .declarators = declarators,
            .span = p.spanFrom(start),
        } };
    }

    fn parseMethodRest(
        p: *Parser,
        start: u32,
        modifiers: ast.Modifiers,
        type_params: []const ast.TypeParam,
        return_type: ast.Type,
        method_name: ast.Name,
    ) Error!ast.Method {
        const params = try p.parseFormalParameters();
        const full_return_type = try p.wrapArray(return_type, p.parseDims());
        const throws: []const ast.Type = if (p.accept(.keyword_throws) != null) try p.parseTypeList() else &.{};
        const default_value: ?ast.ElementValue = if (p.accept(.keyword_default) != null) try p.parseElementValue() else null;
        const method_body: ?ast.Block = if (p.peek(0) == .l_brace) try p.parseBlock() else blk: {
            _ = try p.expect(.semicolon);
            break :blk null;
        };
        return .{
            .modifiers = modifiers,
            .type_params = type_params,
            .return_type = full_return_type,
            .name = method_name,
            .params = params,
            .throws = throws,
            .body = method_body,
            .default_value = default_value,
            .span = p.spanFrom(start),
        };
    }

    fn parseConstructorRest(p: *Parser, start: u32, modifiers: ast.Modifiers, type_params: []const ast.TypeParam) Error!ast.Constructor {
        const constructor_name = try p.parseName();
        const params: ?[]const ast.Param = if (p.peek(0) == .l_paren) try p.parseFormalParameters() else null;
        const throws: []const ast.Type = if (p.accept(.keyword_throws) != null) try p.parseTypeList() else &.{};
        return .{
            .modifiers = modifiers,
            .type_params = type_params,
            .name = constructor_name,
            .params = params,
            .throws = throws,
            .body = try p.parseBlock(),
            .span = p.spanFrom(start),
        };
    }

    fn parseDeclaratorsFrom(p: *Parser, first: ast.Name) Error![]const ast.Declarator {
        var declarators: std.ArrayList(ast.Declarator) = .empty;
        var declarator_name = first;
        while (true) {
            const dims = p.parseDims();
            const init: ?*const ast.Expr = if (p.accept(.equal) != null) try p.parseVariableInitializer() else null;
            try declarators.append(p.arena, .{ .name = declarator_name, .dims = dims, .init = init });
            if (p.accept(.comma) == null) break;
            declarator_name = try p.parseBindingName();
        }
        return declarators.items;
    }

    fn parseDims(p: *Parser) u32 {
        var dims: u32 = 0;
        while (p.peek(0) == .l_bracket and p.peek(1) == .r_bracket) : (dims += 1) p.index += 2;
        return dims;
    }

    fn parseVariableInitializer(p: *Parser) Error!*const ast.Expr {
        return if (p.peek(0) == .l_brace) p.parseArrayInitializer() else p.parseExpression();
    }

    fn parseArrayInitializer(p: *Parser) Error!*const ast.Expr {
        const start = p.index;
        const elements = try p.parseArrayInitializerElements();
        return p.makeExpr(start, .{ .array_initializer = elements });
    }

    fn parseArrayInitializerElements(p: *Parser) Error![]const *const ast.Expr {
        _ = try p.expect(.l_brace);
        var elements: std.ArrayList(*const ast.Expr) = .empty;
        while (p.peek(0) != .r_brace) {
            try elements.append(p.arena, try p.parseVariableInitializer());
            if (p.accept(.comma) == null) break;
        }
        _ = try p.expect(.r_brace);
        return elements.items;
    }

    fn parseFormalParameters(p: *Parser) Error![]const ast.Param {
        _ = try p.expect(.l_paren);
        var params: std.ArrayList(ast.Param) = .empty;
        if (p.accept(.r_paren) != null) return params.items;
        while (true) {
            try params.append(p.arena, try p.parseParam());
            if (p.accept(.comma) == null) break;
        }
        _ = try p.expect(.r_paren);
        return params.items;
    }

    fn parseParam(p: *Parser) Error!ast.Param {
        const modifiers = try p.parseModifiers();
        const base_type = try p.parseType();
        _ = try p.parseAnnotations();
        const variadic = p.accept(.ellipsis) != null;
        const param_name = if (p.peek(0) == .keyword_this) p.nameOf(p.advance()) else try p.parseBindingName();
        const param_type = try p.wrapArray(base_type, p.parseDims());
        return .{ .modifiers = modifiers, .type = param_type, .variadic = variadic, .name = param_name };
    }

    fn wrapArray(p: *Parser, base: ast.Type, dims: u32) Error!ast.Type {
        var result = base;
        for (0..dims) |_| {
            const element = try p.create(result);
            result = .{ .span = base.span, .kind = .{ .array = element } };
        }
        return result;
    }

    fn parseType(p: *Parser) Error!ast.Type {
        const start = p.index;
        const annotations = try p.parseAnnotations();
        var result = try p.parseNonArrayType();
        while (true) {
            const saved = p.mark();
            _ = try p.parseAnnotations();
            if (p.peek(0) != .l_bracket or p.peek(1) != .r_bracket) {
                p.rewind(saved);
                break;
            }
            p.index += 2;
            const element = try p.create(result);
            result = .{ .span = p.spanFrom(start), .kind = .{ .array = element } };
        }
        if (annotations.len == 0) return result;
        return .{
            .span = p.spanFrom(start),
            .kind = .{ .annotated = .{ .annotations = annotations, .type = try p.create(result) } },
        };
    }

    fn parseNonArrayType(p: *Parser) Error!ast.Type {
        const start = p.index;
        if (primitiveOf(p.peek(0))) |primitive| {
            _ = p.advance();
            return .{ .span = p.spanFrom(start), .kind = .{ .primitive = primitive } };
        }
        if (p.accept(.question_mark) != null) {
            const bound: ?ast.Type.Bound = if (p.accept(.keyword_extends) != null)
                .{ .kind = .extends, .type = try p.create(try p.parseType()) }
            else if (p.accept(.keyword_super) != null)
                .{ .kind = .super, .type = try p.create(try p.parseType()) }
            else
                null;
            return .{ .span = p.spanFrom(start), .kind = .{ .wildcard = bound } };
        }
        if (p.peek(0) != .identifier) return p.failExpected("a type");
        if (p.isIdentifier(0, "var") and p.peek(1) == .identifier and p.in_type_label) {
            _ = p.advance();
            return .{ .span = p.spanFrom(start), .kind = .{ .capture = try p.parseName() } };
        }
        return p.parseClassType();
    }

    fn parseClassType(p: *Parser) Error!ast.Type {
        const start = p.index;
        var segments: std.ArrayList(ast.Type.Segment) = .empty;
        while (true) {
            const segment_name = try p.parseName();
            const arguments: ?[]const ast.Type = if (p.peek(0) == .less) try p.parseTypeArguments() else null;
            try segments.append(p.arena, .{ .name = segment_name, .arguments = arguments });
            if (p.peek(0) != .period or (p.peek(1) != .identifier and p.peek(1) != .at)) break;
            _ = p.advance();
            _ = try p.parseAnnotations();
        }
        return .{ .span = p.spanFrom(start), .kind = .{ .named = segments.items } };
    }

    fn parseTypeArguments(p: *Parser) Error![]const ast.Type {
        _ = try p.expect(.less);
        var arguments: std.ArrayList(ast.Type) = .empty;
        if (p.peek(0) != .greater) {
            while (true) {
                try arguments.append(p.arena, try p.parseType());
                if (p.accept(.comma) == null) break;
            }
        }
        _ = try p.expect(.greater);
        return arguments.items;
    }

    fn parseTypeList(p: *Parser) Error![]const ast.Type {
        var types: std.ArrayList(ast.Type) = .empty;
        while (true) {
            try types.append(p.arena, try p.parseType());
            if (p.accept(.comma) == null) break;
        }
        return types.items;
    }

    fn parseTypeParameters(p: *Parser) Error![]const ast.TypeParam {
        _ = try p.expect(.less);
        var params: std.ArrayList(ast.TypeParam) = .empty;
        while (true) {
            const annotations = try p.parseAnnotations();
            const param_name = try p.parseName();
            var bounds: std.ArrayList(ast.Type) = .empty;
            if (p.accept(.keyword_extends) != null) {
                try bounds.append(p.arena, try p.parseType());
                while (p.accept(.ampersand) != null) try bounds.append(p.arena, try p.parseType());
            }
            try params.append(p.arena, .{ .annotations = annotations, .name = param_name, .bounds = bounds.items });
            if (p.accept(.comma) == null) break;
        }
        _ = try p.expect(.greater);
        return params.items;
    }

    fn parseBlock(p: *Parser) Error!ast.Block {
        const start = p.index;
        _ = try p.expect(.l_brace);
        const statements = try p.parseStatementsUntil(&.{.r_brace});
        _ = try p.expect(.r_brace);
        return .{ .statements = statements, .span = p.spanFrom(start) };
    }

    fn parseStatementsUntil(p: *Parser, comptime stops: []const Tag) Allocator.Error![]const ast.Stmt {
        var statements: std.ArrayList(ast.Stmt) = .empty;
        while (std.mem.indexOfScalar(Tag, stops, p.peek(0)) == null and p.peek(0) != .eof) {
            const start = p.index;
            const statement = (try p.recover(parseStatement, .{})) orelse
                ast.Stmt{ .span = p.spanFrom(start), .kind = .invalid };
            try statements.append(p.arena, statement);
        }
        return statements.items;
    }

    fn parseStatement(p: *Parser) Error!ast.Stmt {
        const start = p.index;
        const kind: ast.Stmt.Kind = switch (p.peek(0)) {
            .l_brace => .{ .block = try p.parseBlock() },
            .semicolon => blk: {
                _ = p.advance();
                break :blk .empty;
            },
            .keyword_if => try p.parseIf(),
            .keyword_while => try p.parseWhile(),
            .keyword_do => try p.parseDoWhile(),
            .keyword_for => try p.parseFor(),
            .keyword_return => try p.parseReturn(),
            .keyword_break => .{ .@"break" = try p.parseJumpLabel() },
            .keyword_continue => .{ .@"continue" = try p.parseJumpLabel() },
            .keyword_throw => .{ .throw = try p.parseKeywordAndExpression() },
            .keyword_switch => .{ .@"switch" = try p.parseSwitch() },
            .keyword_try => try p.parseTry(),
            .keyword_synchronized => try p.parseSynchronized(),
            .keyword_assert => try p.parseAssert(),
            .keyword_class,
            .keyword_interface,
            .keyword_enum,
            .keyword_abstract,
            .keyword_final,
            .keyword_static,
            .keyword_strictfp,
            .at,
            => try p.parseLocalDeclaration(start),
            .identifier => try p.parseIdentifierStatement(start),
            else => if (primitiveOf(p.peek(0)) != null and p.peek(1) != .period)
                try p.parseLocalDeclaration(start)
            else
                try p.parseExpressionStatement(),
        };
        return .{ .span = p.spanFrom(start), .kind = kind };
    }

    fn parseIdentifierStatement(p: *Parser, start: u32) Error!ast.Stmt.Kind {
        if (p.isIdentifier(0, "yield") and startsYieldValue(p.peek(1))) return .{ .yield = try p.parseKeywordAndExpression() };
        if (p.startsRecord()) return p.parseLocalDeclaration(start);
        if (p.startsComptimeStatement()) return .{ .@"comptime" = try p.create(try p.parseComptimeStatement()) };
        if (p.peek(1) == .colon) {
            const label = try p.parseName();
            _ = p.advance();
            return .{ .labeled = .{ .label = label, .body = try p.create(try p.parseStatement()) } };
        }
        if (try p.looksLikeLocalVariable()) return p.parseLocalDeclaration(start);
        return p.parseExpressionStatement();
    }

    fn startsComptimeStatement(p: *const Parser) bool {
        if (!p.isIdentifier(0, "comptime")) return false;
        return switch (p.peek(1)) {
            .keyword_if, .keyword_for, .keyword_switch => true,
            else => false,
        };
    }

    fn parseComptimeStatement(p: *Parser) Error!ast.Stmt {
        _ = p.advance();
        const start = p.index;
        const kind: ast.Stmt.Kind = switch (p.peek(0)) {
            .keyword_if => try p.parseIf(),
            .keyword_for => try p.parseFor(),
            else => .{ .@"switch" = try p.parseComptimeSwitch() },
        };
        return .{ .span = p.spanFrom(start), .kind = kind };
    }

    fn startsComptimeValue(p: *const Parser) bool {
        if (!p.isIdentifier(0, "comptime")) return false;
        return switch (p.peek(1)) {
            .keyword_switch, .identifier, .keyword_new, .keyword_this, .integer_literal, .floating_literal, .char_literal, .string_literal, .text_block, .keyword_true, .keyword_false => !p.isIdentifier(1, "when"),
            else => false,
        };
    }

    fn parseComptimeValue(p: *Parser, start: u32) Error!*const ast.Expr {
        _ = p.advance();
        const value_start = p.index;
        const value = if (p.peek(0) == .keyword_switch)
            try p.makeExpr(value_start, .{ .@"switch" = try p.parseComptimeSwitch() })
        else
            try p.parsePostfix(value_start, try p.parsePrimary());
        return p.makeExpr(start, .{ .@"comptime" = value });
    }

    fn parseComptimeSwitch(p: *Parser) Error!ast.Switch {
        const enclosing = p.type_labels;
        defer p.type_labels = enclosing;
        p.type_labels = true;
        return p.parseSwitch();
    }

    fn looksLikeLocalVariable(p: *Parser) Allocator.Error!bool {
        const saved = p.mark();
        defer p.rewind(saved);
        return (try p.attempt(void, probeLocalVariable)) != null;
    }

    fn probeLocalVariable(p: *Parser) Error!void {
        _ = try p.parseModifiers();
        _ = try p.parseType();
        if (p.peek(0) != .identifier and p.peek(0) != .underscore) return p.failExpected("a variable name");
    }

    fn parseLocalDeclaration(p: *Parser, start: u32) Error!ast.Stmt.Kind {
        const modifiers = try p.parseModifiers();
        if (p.startsTypeDeclaration()) return .{ .local_type = try p.parseTypeDeclaration(start, modifiers) };
        const local = try p.parseLocalVariableRest(modifiers);
        _ = try p.expect(.semicolon);
        return .{ .local = local };
    }

    fn parseLocalVariableRest(p: *Parser, modifiers: ast.Modifiers) Error!ast.Local {
        const local_type = try p.parseType();
        const first = try p.parseBindingName();
        return .{ .modifiers = modifiers, .type = local_type, .declarators = try p.parseDeclaratorsFrom(first) };
    }

    fn parseExpressionStatement(p: *Parser) Error!ast.Stmt.Kind {
        const value = try p.parseExpression();
        _ = try p.expect(.semicolon);
        return .{ .expr = value };
    }

    fn parseKeywordAndExpression(p: *Parser) Error!*const ast.Expr {
        _ = p.advance();
        const value = try p.parseExpression();
        _ = try p.expect(.semicolon);
        return value;
    }

    fn parseParenthesized(p: *Parser) Error!*const ast.Expr {
        _ = try p.expect(.l_paren);
        const value = try p.parseExpression();
        _ = try p.expect(.r_paren);
        return value;
    }

    fn parseIf(p: *Parser) Error!ast.Stmt.Kind {
        _ = p.advance();
        const condition = try p.parseParenthesized();
        const then = try p.create(try p.parseStatement());
        const otherwise: ?*const ast.Stmt = if (p.accept(.keyword_else) != null) try p.create(try p.parseStatement()) else null;
        return .{ .@"if" = .{ .condition = condition, .then = then, .otherwise = otherwise } };
    }

    fn parseWhile(p: *Parser) Error!ast.Stmt.Kind {
        _ = p.advance();
        const condition = try p.parseParenthesized();
        return .{ .@"while" = .{ .condition = condition, .body = try p.create(try p.parseStatement()) } };
    }

    fn parseDoWhile(p: *Parser) Error!ast.Stmt.Kind {
        _ = p.advance();
        const loop_body = try p.create(try p.parseStatement());
        _ = try p.expect(.keyword_while);
        const condition = try p.parseParenthesized();
        _ = try p.expect(.semicolon);
        return .{ .do_while = .{ .condition = condition, .body = loop_body } };
    }

    fn parseFor(p: *Parser) Error!ast.Stmt.Kind {
        _ = p.advance();
        _ = try p.expect(.l_paren);
        var init: []const ast.Stmt = &.{};
        if (p.peek(0) != .semicolon) {
            const init_start = p.index;
            if (try p.looksLikeLocalVariable()) {
                const modifiers = try p.parseModifiers();
                const variable_type = try p.parseType();
                const variable_name = try p.parseBindingName();
                if (p.accept(.colon) != null) {
                    const iterable = try p.parseExpression();
                    _ = try p.expect(.r_paren);
                    return .{ .for_each = .{
                        .modifiers = modifiers,
                        .type = variable_type,
                        .name = variable_name,
                        .iterable = iterable,
                        .body = try p.create(try p.parseStatement()),
                    } };
                }
                const local: ast.Local = .{
                    .modifiers = modifiers,
                    .type = variable_type,
                    .declarators = try p.parseDeclaratorsFrom(variable_name),
                };
                init = try p.one(ast.Stmt, .{ .span = p.spanFrom(init_start), .kind = .{ .local = local } });
            } else {
                var expressions: std.ArrayList(ast.Stmt) = .empty;
                while (true) {
                    const expression_start = p.index;
                    const value = try p.parseExpression();
                    try expressions.append(p.arena, .{ .span = p.spanFrom(expression_start), .kind = .{ .expr = value } });
                    if (p.accept(.comma) == null) break;
                }
                init = expressions.items;
            }
        }
        _ = try p.expect(.semicolon);
        const condition: ?*const ast.Expr = if (p.peek(0) != .semicolon) try p.parseExpression() else null;
        _ = try p.expect(.semicolon);
        var update: std.ArrayList(*const ast.Expr) = .empty;
        if (p.peek(0) != .r_paren) {
            while (true) {
                try update.append(p.arena, try p.parseExpression());
                if (p.accept(.comma) == null) break;
            }
        }
        _ = try p.expect(.r_paren);
        return .{ .@"for" = .{
            .init = init,
            .condition = condition,
            .update = update.items,
            .body = try p.create(try p.parseStatement()),
        } };
    }

    fn parseReturn(p: *Parser) Error!ast.Stmt.Kind {
        _ = p.advance();
        const value: ?*const ast.Expr = if (p.peek(0) != .semicolon) try p.parseExpression() else null;
        _ = try p.expect(.semicolon);
        return .{ .@"return" = value };
    }

    fn parseJumpLabel(p: *Parser) Error!?ast.Name {
        _ = p.advance();
        const label: ?ast.Name = if (p.peek(0) == .identifier) try p.parseName() else null;
        _ = try p.expect(.semicolon);
        return label;
    }

    fn parseSynchronized(p: *Parser) Error!ast.Stmt.Kind {
        _ = p.advance();
        const lock = try p.parseParenthesized();
        return .{ .synchronized = .{ .lock = lock, .body = try p.parseBlock() } };
    }

    fn parseAssert(p: *Parser) Error!ast.Stmt.Kind {
        _ = p.advance();
        const condition = try p.parseExpression();
        const message: ?*const ast.Expr = if (p.accept(.colon) != null) try p.parseExpression() else null;
        _ = try p.expect(.semicolon);
        return .{ .assert = .{ .condition = condition, .message = message } };
    }

    fn parseTry(p: *Parser) Error!ast.Stmt.Kind {
        const try_token = p.advance();
        var resources: std.ArrayList(ast.Resource) = .empty;
        if (p.accept(.l_paren) != null) {
            while (p.peek(0) != .r_paren) {
                try resources.append(p.arena, try p.parseResource());
                if (p.accept(.semicolon) == null) break;
            }
            _ = try p.expect(.r_paren);
        }
        const try_body = try p.parseBlock();
        var catches: std.ArrayList(ast.Catch) = .empty;
        while (p.accept(.keyword_catch) != null) try catches.append(p.arena, try p.parseCatch());
        const finally: ?ast.Block = if (p.accept(.keyword_finally) != null) try p.parseBlock() else null;
        if (resources.items.len == 0 and catches.items.len == 0 and finally == null) {
            return p.fail("'try' needs a 'catch', a 'finally', or resources", spanOf(try_token));
        }
        return .{ .@"try" = .{
            .resources = resources.items,
            .body = try_body,
            .catches = catches.items,
            .finally = finally,
        } };
    }

    fn parseResource(p: *Parser) Error!ast.Resource {
        if (!try p.looksLikeLocalVariable()) return .{ .expr = try p.parseExpression() };
        const modifiers = try p.parseModifiers();
        const resource_type = try p.parseType();
        const resource_name = try p.parseBindingName();
        _ = try p.expect(.equal);
        return .{ .declaration = .{
            .modifiers = modifiers,
            .type = resource_type,
            .name = resource_name,
            .init = try p.parseExpression(),
        } };
    }

    fn parseCatch(p: *Parser) Error!ast.Catch {
        _ = try p.expect(.l_paren);
        const modifiers = try p.parseModifiers();
        var types: std.ArrayList(ast.Type) = .empty;
        try types.append(p.arena, try p.parseType());
        while (p.accept(.pipe) != null) try types.append(p.arena, try p.parseType());
        const catch_name = try p.parseBindingName();
        _ = try p.expect(.r_paren);
        return .{ .modifiers = modifiers, .types = types.items, .name = catch_name, .body = try p.parseBlock() };
    }

    fn parseSwitch(p: *Parser) Error!ast.Switch {
        const type_labels = p.type_labels;
        p.type_labels = false;
        _ = try p.expect(.keyword_switch);
        const selector = try p.parseParenthesized();
        _ = try p.expect(.l_brace);
        var cases: std.ArrayList(ast.Case) = .empty;
        while (p.peek(0) != .r_brace and p.peek(0) != .eof) try cases.append(p.arena, try p.parseCase(type_labels));
        _ = try p.expect(.r_brace);
        return .{ .selector = selector, .cases = cases.items };
    }

    fn parseCase(p: *Parser, type_labels: bool) Error!ast.Case {
        const start = p.index;
        var labels: std.ArrayList(ast.Label) = .empty;
        if (p.accept(.keyword_default) != null) {
            try labels.append(p.arena, .default);
        } else {
            _ = try p.expect(.keyword_case);
            while (true) {
                try labels.append(p.arena, if (type_labels) try p.parseComptimeLabel() else try p.parseCaseLabel());
                if (p.accept(.comma) == null) break;
            }
        }
        const guard: ?*const ast.Expr = if (p.isIdentifier(0, "when")) blk: {
            _ = p.advance();
            const enclosing = p.case_arrow;
            defer p.case_arrow = enclosing;
            p.case_arrow = p.nextArrow();
            break :blk try p.parseExpression();
        } else null;
        if (p.accept(.arrow) != null) {
            const case_body = try p.one(ast.Stmt, try p.parseArrowCaseBody());
            return .{ .labels = labels.items, .guard = guard, .arrow = true, .body = case_body, .span = p.spanFrom(start) };
        }
        _ = try p.expect(.colon);
        const statements = try p.parseStatementsUntil(&.{ .keyword_case, .keyword_default, .r_brace });
        return .{ .labels = labels.items, .guard = guard, .arrow = false, .body = statements, .span = p.spanFrom(start) };
    }

    fn parseArrowCaseBody(p: *Parser) Error!ast.Stmt {
        if (p.peek(0) == .l_brace or p.peek(0) == .keyword_throw) return p.parseStatement();
        const start = p.index;
        if (p.isIdentifier(0, "comptime") and p.peek(1) == .keyword_switch) {
            const inner = try p.parseComptimeStatement();
            if (p.accept(.semicolon) == null) return .{ .span = p.spanFrom(start), .kind = .{ .@"comptime" = try p.create(inner) } };
            const value = try p.makeExpr(start, .{ .@"switch" = inner.kind.@"switch" });
            return .{ .span = p.spanFrom(start), .kind = .{ .expr = try p.makeExpr(start, .{ .@"comptime" = value }) } };
        }
        return .{ .span = p.spanFrom(start), .kind = try p.parseExpressionStatement() };
    }

    fn parseCaseLabel(p: *Parser) Error!ast.Label {
        if (p.accept(.keyword_default) != null) return .default;
        if (try p.attempt(ast.Pattern, parseTopLevelPattern)) |pattern| return .{ .pattern = pattern };
        return .{ .expr = try p.parseConditional() };
    }

    fn parseComptimeLabel(p: *Parser) Error!ast.Label {
        if (p.accept(.keyword_default) != null) return .default;
        const named = p.peek(0) == .identifier or primitiveOf(p.peek(0)) != null;
        const enclosing = p.in_type_label;
        defer p.in_type_label = enclosing;
        p.in_type_label = named;
        return if (named) .{ .type = try p.parseType() } else .{ .expr = try p.parseConditional() };
    }

    fn parseTopLevelPattern(p: *Parser) Error!ast.Pattern {
        const start = p.index;
        const modifiers = try p.parseModifiers();
        const pattern_type = try p.parseType();
        return p.parsePatternAfterType(start, modifiers, pattern_type);
    }

    fn parseNestedPattern(p: *Parser) Error!ast.Pattern {
        const start = p.index;
        if (p.peek(0) == .underscore and (p.peek(1) == .comma or p.peek(1) == .r_paren)) {
            _ = p.advance();
            return .{ .span = p.spanFrom(start), .kind = .any };
        }
        return p.parseTopLevelPattern();
    }

    fn parsePatternAfterType(p: *Parser, start: u32, modifiers: ast.Modifiers, pattern_type: ast.Type) Error!ast.Pattern {
        if (p.accept(.l_paren) != null) {
            var components: std.ArrayList(ast.Pattern) = .empty;
            if (p.peek(0) != .r_paren) {
                while (true) {
                    try components.append(p.arena, try p.parseNestedPattern());
                    if (p.accept(.comma) == null) break;
                }
            }
            _ = try p.expect(.r_paren);
            return .{ .span = p.spanFrom(start), .kind = .{ .record = .{ .type = pattern_type, .components = components.items } } };
        }
        if (p.peek(0) != .identifier and p.peek(0) != .underscore) return p.failExpected("a pattern variable");
        const binding_name = try p.parseBindingName();
        return .{
            .span = p.spanFrom(start),
            .kind = .{ .binding = .{ .modifiers = modifiers, .type = pattern_type, .name = binding_name } },
        };
    }

    fn parseExpression(p: *Parser) Error!*const ast.Expr {
        if (p.startsLambda()) return p.parseLambda();
        const start = p.index;
        const target = try p.parseConditional();
        const operator = p.assignOperator() orelse return target;
        p.index += operator.tokens;
        const value = try p.parseExpression();
        return p.makeExpr(start, .{ .assign = .{ .op = operator.op, .target = target, .value = value } });
    }

    fn startsLambda(p: *const Parser) bool {
        return switch (p.peek(0)) {
            .identifier, .underscore => p.isLambdaArrow(p.index + 1),
            .l_paren => if (p.matchingParen(p.index)) |close| p.isLambdaArrow(close + 1) else false,
            else => false,
        };
    }

    fn isLambdaArrow(p: *const Parser, at: u32) bool {
        return at < p.tokens.len and p.tokens[at].tag == .arrow and at != p.case_arrow;
    }

    fn nextArrow(p: *const Parser) ?u32 {
        var depth: u32 = 0;
        for (p.tokens[p.index..], p.index..) |token, at| switch (token.tag) {
            .l_paren, .l_brace, .l_bracket => depth += 1,
            .r_paren, .r_brace, .r_bracket => {
                if (depth == 0) return null;
                depth -= 1;
            },
            .arrow => if (depth == 0) return @intCast(at),
            else => {},
        };
        return null;
    }

    fn matchingParen(p: *const Parser, open: u32) ?u32 {
        var depth: u32 = 0;
        for (p.tokens[open..], open..) |token, at| {
            switch (token.tag) {
                .l_paren => depth += 1,
                .r_paren => {
                    depth -= 1;
                    if (depth == 0) return @intCast(at);
                },
                .eof => return null,
                else => {},
            }
        }
        return null;
    }

    fn greaterSequence(p: *const Parser) GreaterSequence {
        var count: u32 = 1;
        while (count < 3 and p.peek(count) == .greater and p.adjacent(count - 1)) count += 1;
        const assigns = p.peek(count) == .equal and p.adjacent(count - 1);
        return switch (count) {
            1 => if (assigns) .{ .kind = .greater_equal, .tokens = 2 } else .{ .kind = .greater, .tokens = 1 },
            2 => if (assigns) .{ .kind = .shift_right_equal, .tokens = 3 } else .{ .kind = .shift_right, .tokens = 2 },
            else => if (assigns) .{ .kind = .unsigned_shift_right_equal, .tokens = 4 } else .{ .kind = .unsigned_shift_right, .tokens = 3 },
        };
    }

    fn assignOperator(p: *const Parser) ?AssignOperator {
        const op: ast.Expr.AssignOp = switch (p.peek(0)) {
            .equal => .assign,
            .plus_equal => .add,
            .minus_equal => .subtract,
            .asterisk_equal => .multiply,
            .slash_equal => .divide,
            .percent_equal => .remainder,
            .ampersand_equal => .bit_and,
            .pipe_equal => .bit_or,
            .caret_equal => .bit_xor,
            .shift_left_equal => .shift_left,
            .greater => {
                const sequence = p.greaterSequence();
                return switch (sequence.kind) {
                    .shift_right_equal => .{ .op = .shift_right, .tokens = sequence.tokens },
                    .unsigned_shift_right_equal => .{ .op = .unsigned_shift_right, .tokens = sequence.tokens },
                    else => null,
                };
            },
            else => return null,
        };
        return .{ .op = op, .tokens = 1 };
    }

    fn binaryOperator(p: *const Parser) ?BinaryOperator {
        const op: ast.Expr.BinaryOp, const precedence: u8 = switch (p.peek(0)) {
            .pipe_pipe => .{ .logical_or, 1 },
            .ampersand_ampersand => .{ .logical_and, 2 },
            .pipe => .{ .bit_or, 3 },
            .caret => .{ .bit_xor, 4 },
            .ampersand => .{ .bit_and, 5 },
            .equal_equal => .{ .equal, 6 },
            .bang_equal => .{ .not_equal, 6 },
            .less => .{ .less, 7 },
            .less_equal => .{ .less_equal, 7 },
            .shift_left => .{ .shift_left, 8 },
            .plus => .{ .add, 9 },
            .minus => .{ .subtract, 9 },
            .asterisk => .{ .multiply, 10 },
            .slash => .{ .divide, 10 },
            .percent => .{ .remainder, 10 },
            .keyword_instanceof => return .{ .op = null, .precedence = 7, .tokens = 1 },
            .greater => {
                const sequence = p.greaterSequence();
                return switch (sequence.kind) {
                    .greater => .{ .op = .greater, .precedence = 7, .tokens = sequence.tokens },
                    .greater_equal => .{ .op = .greater_equal, .precedence = 7, .tokens = sequence.tokens },
                    .shift_right => .{ .op = .shift_right, .precedence = 8, .tokens = sequence.tokens },
                    .unsigned_shift_right => .{ .op = .unsigned_shift_right, .precedence = 8, .tokens = sequence.tokens },
                    else => null,
                };
            },
            else => return null,
        };
        return .{ .op = op, .precedence = precedence, .tokens = 1 };
    }

    fn parseConditional(p: *Parser) Error!*const ast.Expr {
        const start = p.index;
        const condition = try p.parseBinary(1);
        if (p.accept(.question_mark) == null) return condition;
        const then = try p.parseExpression();
        _ = try p.expect(.colon);
        const otherwise = if (p.startsLambda()) try p.parseLambda() else try p.parseConditional();
        return p.makeExpr(start, .{ .conditional = .{ .condition = condition, .then = then, .otherwise = otherwise } });
    }

    fn parseBinary(p: *Parser, min_precedence: u8) Error!*const ast.Expr {
        const start = p.index;
        var lhs = try p.parseUnary();
        while (p.binaryOperator()) |operator| {
            if (operator.precedence < min_precedence) break;
            p.index += operator.tokens;
            const op = operator.op orelse {
                lhs = try p.parseInstanceofRest(start, lhs);
                continue;
            };
            const rhs = try p.parseBinary(operator.precedence + 1);
            lhs = try p.makeExpr(start, .{ .binary = .{ .op = op, .lhs = lhs, .rhs = rhs } });
        }
        return lhs;
    }

    fn parseInstanceofRest(p: *Parser, start: u32, operand: *const ast.Expr) Error!*const ast.Expr {
        const type_start = p.index;
        const modifiers = try p.parseModifiers();
        const target_type = try p.parseType();
        const target: ast.Expr.InstanceOf.Target = switch (p.peek(0)) {
            .identifier, .underscore, .l_paren => .{ .pattern = try p.parsePatternAfterType(type_start, modifiers, target_type) },
            else => .{ .type = target_type },
        };
        return p.makeExpr(start, .{ .instanceof = .{ .operand = operand, .target = target } });
    }

    fn parseUnary(p: *Parser) Error!*const ast.Expr {
        const start = p.index;
        const prefix: ?ast.Expr.UnaryOp = switch (p.peek(0)) {
            .plus => .plus,
            .minus => .negate,
            .bang => .not,
            .tilde => .complement,
            .plus_plus => .pre_increment,
            .minus_minus => .pre_decrement,
            else => null,
        };
        if (prefix) |op| {
            _ = p.advance();
            const operand = try p.parseUnary();
            return p.makeExpr(start, .{ .unary = .{ .op = op, .operand = operand } });
        }
        if (p.peek(0) == .l_paren) {
            if (try p.attempt([]const ast.Type, parseCastPrefix)) |types| {
                const operand = if (p.startsLambda()) try p.parseLambda() else try p.parseUnary();
                return p.makeExpr(start, .{ .cast = .{ .types = types, .operand = operand } });
            }
        }
        if (p.startsComptimeValue()) return p.parseComptimeValue(start);
        return p.parsePostfix(start, try p.parsePrimary());
    }

    fn parseCastPrefix(p: *Parser) Error![]const ast.Type {
        _ = try p.expect(.l_paren);
        var types: std.ArrayList(ast.Type) = .empty;
        try types.append(p.arena, try p.parseType());
        while (p.accept(.ampersand) != null) try types.append(p.arena, try p.parseType());
        _ = try p.expect(.r_paren);
        const primitive_cast = types.items.len == 1 and types.items[0].kind == .primitive;
        if (!primitive_cast and !startsCastOperand(p.peek(0))) return p.failExpected("a cast operand");
        return types.items;
    }

    fn parsePrimary(p: *Parser) Error!*const ast.Expr {
        const start = p.index;
        switch (p.peek(0)) {
            .integer_literal => return p.parseLiteral(.integer),
            .floating_literal => return p.parseLiteral(.floating),
            .char_literal => return p.parseLiteral(.char),
            .string_literal => return p.parseLiteral(.string),
            .text_block => return p.parseLiteral(.text_block),
            .keyword_true => return p.parseLiteral(.true),
            .keyword_false => return p.parseLiteral(.false),
            .keyword_null => return p.parseLiteral(.null),
            .identifier => {
                if (p.peek(1) == .less) {
                    if (try p.attempt(*const ast.Expr, parseTypeMethodRef)) |method_ref| return method_ref;
                }
                const primary_name = try p.parseName();
                if (p.peek(0) == .l_paren) {
                    const arguments = try p.parseArguments();
                    return p.makeExpr(start, .{ .call = .{ .target = null, .type_arguments = &.{}, .name = primary_name, .arguments = arguments } });
                }
                return p.makeExpr(start, .{ .name = primary_name });
            },
            .keyword_this => {
                _ = p.advance();
                if (p.peek(0) == .l_paren) return p.makeExpr(start, .{ .constructor_call = .{ .kind = .this, .qualifier = null, .arguments = try p.parseArguments() } });
                return p.makeExpr(start, .{ .this = null });
            },
            .keyword_super => {
                _ = p.advance();
                if (p.peek(0) == .l_paren) return p.makeExpr(start, .{ .constructor_call = .{ .kind = .super, .qualifier = null, .arguments = try p.parseArguments() } });
                return p.makeExpr(start, .{ .super = null });
            },
            .keyword_new => return p.parseNew(start, null),
            .keyword_switch => return p.makeExpr(start, .{ .@"switch" = try p.parseSwitch() }),
            .l_paren => return p.parseParenthesized(),
            else => {
                if (primitiveOf(p.peek(0)) == null) return p.failExpected("an expression");
                return p.parseTypeSuffix(start, try p.parseType());
            },
        }
    }

    fn parseLiteral(p: *Parser, comptime kind: @FieldType(ast.Expr.Literal, "kind")) Error!*const ast.Expr {
        const token = p.advance();
        return p.create(ast.Expr{
            .span = spanOf(token),
            .kind = .{ .literal = .{ .kind = kind, .text = token.text(p.source) } },
        });
    }

    fn parseTypeMethodRef(p: *Parser) Error!*const ast.Expr {
        const start = p.index;
        const target_type = try p.parseType();
        if (p.peek(0) != .colon_colon) return p.failExpected("'::'");
        return p.parseMethodRefRest(start, .{ .type = target_type });
    }

    fn parseTypeSuffix(p: *Parser, start: u32, target_type: ast.Type) Error!*const ast.Expr {
        if (p.peek(0) == .colon_colon) return p.parseMethodRefRest(start, .{ .type = target_type });
        _ = try p.expect(.period);
        _ = try p.expect(.keyword_class);
        return p.makeExpr(start, .{ .class_literal = target_type });
    }

    fn parseMethodRefRest(p: *Parser, start: u32, target: ast.Expr.MethodRef.Target) Error!*const ast.Expr {
        _ = try p.expect(.colon_colon);
        const type_arguments: []const ast.Type = if (p.peek(0) == .less) try p.parseTypeArguments() else &.{};
        const method_name = if (p.peek(0) == .keyword_new) p.nameOf(p.advance()) else try p.parseName();
        return p.makeExpr(start, .{ .method_ref = .{ .target = target, .type_arguments = type_arguments, .name = method_name } });
    }

    fn parsePostfix(p: *Parser, start: u32, initial: *const ast.Expr) Error!*const ast.Expr {
        var result = initial;
        while (true) {
            switch (p.peek(0)) {
                .period => result = try p.parseMemberSuffix(start, result),
                .l_bracket => {
                    if (p.peek(1) == .r_bracket) {
                        const array_type = try p.wrapArray(try p.exprToType(result), p.parseDims());
                        result = try p.parseTypeSuffix(start, array_type);
                        continue;
                    }
                    _ = p.advance();
                    const index = try p.parseExpression();
                    _ = try p.expect(.r_bracket);
                    result = try p.makeExpr(start, .{ .index = .{ .target = result, .index = index } });
                },
                .colon_colon => result = try p.parseMethodRefRest(start, .{ .expr = result }),
                .plus_plus => {
                    _ = p.advance();
                    result = try p.makeExpr(start, .{ .unary = .{ .op = .post_increment, .operand = result } });
                },
                .minus_minus => {
                    _ = p.advance();
                    result = try p.makeExpr(start, .{ .unary = .{ .op = .post_decrement, .operand = result } });
                },
                else => return result,
            }
        }
    }

    fn parseMemberSuffix(p: *Parser, start: u32, target: *const ast.Expr) Error!*const ast.Expr {
        _ = try p.expect(.period);
        switch (p.peek(0)) {
            .identifier, .less => {
                const type_arguments: []const ast.Type = if (p.peek(0) == .less) try p.parseTypeArguments() else &.{};
                const member_name = try p.parseName();
                if (p.peek(0) == .l_paren or type_arguments.len > 0) {
                    const arguments = try p.parseArguments();
                    return p.makeExpr(start, .{ .call = .{
                        .target = target,
                        .type_arguments = type_arguments,
                        .name = member_name,
                        .arguments = arguments,
                    } });
                }
                return p.makeExpr(start, .{ .field = .{ .target = target, .name = member_name } });
            },
            .keyword_this => {
                _ = p.advance();
                return p.makeExpr(start, .{ .this = target });
            },
            .keyword_super => {
                _ = p.advance();
                if (p.peek(0) == .l_paren) {
                    return p.makeExpr(start, .{ .constructor_call = .{ .kind = .super, .qualifier = target, .arguments = try p.parseArguments() } });
                }
                return p.makeExpr(start, .{ .super = target });
            },
            .keyword_class => {
                _ = p.advance();
                return p.makeExpr(start, .{ .class_literal = try p.exprToType(target) });
            },
            .keyword_new => return p.parseNew(start, target),
            else => return p.failExpected("a member name"),
        }
    }

    fn exprToType(p: *Parser, value: *const ast.Expr) Error!ast.Type {
        var segments: std.ArrayList(ast.Type.Segment) = .empty;
        try p.collectTypeSegments(value, &segments);
        return .{ .span = value.span, .kind = .{ .named = segments.items } };
    }

    fn collectTypeSegments(p: *Parser, value: *const ast.Expr, segments: *std.ArrayList(ast.Type.Segment)) Error!void {
        switch (value.kind) {
            .name => |simple| try segments.append(p.arena, .{ .name = simple, .arguments = null }),
            .field => |access| {
                try p.collectTypeSegments(access.target, segments);
                try segments.append(p.arena, .{ .name = access.name, .arguments = null });
            },
            else => return p.fail("expected a type", value.span),
        }
    }

    fn parseNew(p: *Parser, start: u32, outer: ?*const ast.Expr) Error!*const ast.Expr {
        _ = try p.expect(.keyword_new);
        if (p.peek(0) == .less) _ = try p.parseTypeArguments();
        _ = try p.parseAnnotations();
        const created_type = try p.parseNonArrayType();
        if (p.peek(0) == .l_bracket) return p.parseNewArrayRest(start, created_type);
        const arguments = try p.parseArguments();
        const anonymous_body: ?[]const ast.Member = if (p.peek(0) == .l_brace) try p.parseClassBody(null) else null;
        return p.makeExpr(start, .{ .new = .{
            .outer = outer,
            .type = created_type,
            .arguments = arguments,
            .body = anonymous_body,
        } });
    }

    fn parseNewArrayRest(p: *Parser, start: u32, element: ast.Type) Error!*const ast.Expr {
        var dimensions: std.ArrayList(*const ast.Expr) = .empty;
        var extra_dimensions: u32 = 0;
        while (p.peek(0) == .l_bracket) {
            if (p.peek(1) == .r_bracket) {
                p.index += 2;
                extra_dimensions += 1;
                continue;
            }
            if (extra_dimensions > 0) break;
            _ = p.advance();
            try dimensions.append(p.arena, try p.parseExpression());
            _ = try p.expect(.r_bracket);
        }
        const initializer: ?[]const *const ast.Expr = if (p.peek(0) == .l_brace) try p.parseArrayInitializerElements() else null;
        return p.makeExpr(start, .{ .new_array = .{
            .element = element,
            .dimensions = dimensions.items,
            .extra_dimensions = extra_dimensions,
            .initializer = initializer,
        } });
    }

    fn parseArguments(p: *Parser) Error![]const *const ast.Expr {
        _ = try p.expect(.l_paren);
        var arguments: std.ArrayList(*const ast.Expr) = .empty;
        if (p.peek(0) != .r_paren) {
            while (true) {
                try arguments.append(p.arena, try p.parseExpression());
                if (p.accept(.comma) == null) break;
            }
        }
        _ = try p.expect(.r_paren);
        return arguments.items;
    }

    fn parseLambda(p: *Parser) Error!*const ast.Expr {
        const start = p.index;
        const params: ast.Expr.Lambda.Params = if (p.peek(0) != .l_paren)
            .{ .inferred = try p.one(ast.Name, try p.parseBindingName()) }
        else if (p.lambdaParamsAreInferred())
            .{ .inferred = try p.parseInferredLambdaParams() }
        else
            .{ .typed = try p.parseFormalParameters() };
        _ = try p.expect(.arrow);
        const lambda_body: ast.Expr.Lambda.Body = if (p.peek(0) == .l_brace)
            .{ .block = try p.parseBlock() }
        else
            .{ .expr = try p.parseExpression() };
        return p.makeExpr(start, .{ .lambda = .{ .params = params, .body = lambda_body } });
    }

    fn lambdaParamsAreInferred(p: *const Parser) bool {
        if (p.peek(1) == .r_paren) return true;
        const named = p.peek(1) == .identifier or p.peek(1) == .underscore;
        return named and (p.peek(2) == .comma or p.peek(2) == .r_paren);
    }

    fn parseInferredLambdaParams(p: *Parser) Error![]const ast.Name {
        _ = try p.expect(.l_paren);
        var names: std.ArrayList(ast.Name) = .empty;
        if (p.peek(0) != .r_paren) {
            while (true) {
                try names.append(p.arena, try p.parseBindingName());
                if (p.accept(.comma) == null) break;
            }
        }
        _ = try p.expect(.r_paren);
        return names.items;
    }
};

fn Payload(comptime f: anytype) type {
    const return_type = @typeInfo(@TypeOf(f)).@"fn".return_type.?;
    return @typeInfo(return_type).error_union.payload;
}

fn spanOf(token: Token) ast.Span {
    return .{ .start = token.loc.start, .end = token.loc.end };
}

fn primitiveOf(tag: Tag) ?ast.Type.Primitive {
    return switch (tag) {
        .keyword_boolean => .boolean,
        .keyword_byte => .byte,
        .keyword_short => .short,
        .keyword_int => .int,
        .keyword_long => .long,
        .keyword_char => .char,
        .keyword_float => .float,
        .keyword_double => .double,
        .keyword_void => .void,
        else => null,
    };
}

fn startsDeclarationKeyword(tag: Tag) bool {
    return switch (tag) {
        .keyword_class,
        .keyword_interface,
        .keyword_abstract,
        .keyword_public,
        .keyword_protected,
        .keyword_private,
        .keyword_static,
        .keyword_strictfp,
        .keyword_final,
        .at,
        => true,
        else => false,
    };
}

fn startsYieldValue(tag: Tag) bool {
    return switch (tag) {
        .identifier,
        .integer_literal,
        .floating_literal,
        .char_literal,
        .string_literal,
        .text_block,
        .keyword_true,
        .keyword_false,
        .keyword_null,
        .keyword_this,
        .keyword_super,
        .keyword_new,
        .keyword_switch,
        .l_paren,
        .bang,
        .tilde,
        .plus,
        .minus,
        => true,
        else => false,
    };
}

fn startsCastOperand(tag: Tag) bool {
    return switch (tag) {
        .identifier,
        .underscore,
        .integer_literal,
        .floating_literal,
        .char_literal,
        .string_literal,
        .text_block,
        .keyword_true,
        .keyword_false,
        .keyword_null,
        .keyword_this,
        .keyword_super,
        .keyword_new,
        .keyword_switch,
        .l_paren,
        .bang,
        .tilde,
        => true,
        else => primitiveOf(tag) != null,
    };
}
