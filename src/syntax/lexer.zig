const std = @import("std");

pub const Token = struct {
    tag: Tag,
    loc: Loc,

    pub const Loc = struct {
        start: u32,
        end: u32,
    };

    pub const Tag = enum {
        invalid,
        eof,
        identifier,
        integer_literal,
        floating_literal,
        char_literal,
        string_literal,
        text_block,

        l_paren,
        r_paren,
        l_brace,
        r_brace,
        l_bracket,
        r_bracket,
        semicolon,
        comma,
        period,
        ellipsis,
        at,
        colon,
        colon_colon,
        question_mark,
        arrow,
        tilde,
        equal,
        equal_equal,
        bang,
        bang_equal,
        less,
        less_equal,
        shift_left,
        shift_left_equal,
        greater,
        ampersand,
        ampersand_ampersand,
        ampersand_equal,
        pipe,
        pipe_pipe,
        pipe_equal,
        caret,
        caret_equal,
        plus,
        plus_plus,
        plus_equal,
        minus,
        minus_minus,
        minus_equal,
        asterisk,
        asterisk_equal,
        slash,
        slash_equal,
        percent,
        percent_equal,

        underscore,
        keyword_abstract,
        keyword_assert,
        keyword_boolean,
        keyword_break,
        keyword_byte,
        keyword_case,
        keyword_catch,
        keyword_char,
        keyword_class,
        keyword_const,
        keyword_continue,
        keyword_default,
        keyword_do,
        keyword_double,
        keyword_else,
        keyword_enum,
        keyword_extends,
        keyword_false,
        keyword_final,
        keyword_finally,
        keyword_float,
        keyword_for,
        keyword_goto,
        keyword_if,
        keyword_implements,
        keyword_import,
        keyword_instanceof,
        keyword_int,
        keyword_interface,
        keyword_long,
        keyword_native,
        keyword_new,
        keyword_null,
        keyword_package,
        keyword_private,
        keyword_protected,
        keyword_public,
        keyword_return,
        keyword_short,
        keyword_static,
        keyword_strictfp,
        keyword_super,
        keyword_switch,
        keyword_synchronized,
        keyword_this,
        keyword_throw,
        keyword_throws,
        keyword_transient,
        keyword_true,
        keyword_try,
        keyword_void,
        keyword_volatile,
        keyword_while,
    };

    pub const keywords = std.StaticStringMap(Tag).initComptime(keywordEntries());

    fn keywordEntries() []const struct { []const u8, Tag } {
        const prefix = "keyword_";
        comptime var entries: []const struct { []const u8, Tag } = &.{.{ "_", .underscore }};
        inline for (std.meta.fieldNames(Tag)) |name| {
            if (comptime std.mem.startsWith(u8, name, prefix)) {
                entries = entries ++ .{.{ name[prefix.len..], @field(Tag, name) }};
            }
        }
        return entries;
    }

    pub fn text(token: Token, source: []const u8) []const u8 {
        return source[token.loc.start..token.loc.end];
    }

    pub fn describe(tag: Tag) []const u8 {
        return switch (tag) {
            .invalid => "an invalid token",
            .eof => "end of file",
            .identifier => "an identifier",
            .integer_literal => "an integer literal",
            .floating_literal => "a floating-point literal",
            .char_literal => "a char literal",
            .string_literal => "a string literal",
            .text_block => "a text block",
            .l_paren => "'('",
            .r_paren => "')'",
            .l_brace => "'{'",
            .r_brace => "'}'",
            .l_bracket => "'['",
            .r_bracket => "']'",
            .semicolon => "';'",
            .comma => "','",
            .period => "'.'",
            .ellipsis => "'...'",
            .at => "'@'",
            .colon => "':'",
            .colon_colon => "'::'",
            .question_mark => "'?'",
            .arrow => "'->'",
            .tilde => "'~'",
            .equal => "'='",
            .equal_equal => "'=='",
            .bang => "'!'",
            .bang_equal => "'!='",
            .less => "'<'",
            .less_equal => "'<='",
            .shift_left => "'<<'",
            .shift_left_equal => "'<<='",
            .greater => "'>'",
            .ampersand => "'&'",
            .ampersand_ampersand => "'&&'",
            .ampersand_equal => "'&='",
            .pipe => "'|'",
            .pipe_pipe => "'||'",
            .pipe_equal => "'|='",
            .caret => "'^'",
            .caret_equal => "'^='",
            .plus => "'+'",
            .plus_plus => "'++'",
            .plus_equal => "'+='",
            .minus => "'-'",
            .minus_minus => "'--'",
            .minus_equal => "'-='",
            .asterisk => "'*'",
            .asterisk_equal => "'*='",
            .slash => "'/'",
            .slash_equal => "'/='",
            .percent => "'%'",
            .percent_equal => "'%='",
            .underscore => "'_'",
            inline else => |keyword| comptime "'" ++ @tagName(keyword)["keyword_".len..] ++ "'",
        };
    }
};

pub const Lexer = struct {
    source: []const u8,
    index: u32,

    pub fn init(source: []const u8) Lexer {
        std.debug.assert(source.len < std.math.maxInt(u32));
        return .{ .source = source, .index = 0 };
    }

    pub fn next(self: *Lexer) Token {
        if (self.skipTrivia()) |unterminated_comment| return unterminated_comment;
        const start = self.index;
        const tag = self.scan();
        return .{ .tag = tag, .loc = .{ .start = start, .end = self.index } };
    }

    fn peek(self: Lexer, offset: u32) u8 {
        const at = self.index + offset;
        return if (at < self.source.len) self.source[at] else 0;
    }

    fn atEnd(self: Lexer) bool {
        return self.index >= self.source.len;
    }

    fn skipTrivia(self: *Lexer) ?Token {
        while (!self.atEnd()) {
            switch (self.peek(0)) {
                ' ', '\t', '\n', '\r', '\x0c' => self.index += 1,
                '/' => switch (self.peek(1)) {
                    '/' => self.skipLineComment(),
                    '*' => if (!self.skipBlockComment()) return self.unterminatedFrom(self.index),
                    else => return null,
                },
                else => return null,
            }
        }
        return null;
    }

    fn skipLineComment(self: *Lexer) void {
        const rest = self.source[self.index..];
        self.index += @intCast(std.mem.indexOfScalar(u8, rest, '\n') orelse rest.len);
    }

    fn skipBlockComment(self: *Lexer) bool {
        const close = std.mem.indexOfPos(u8, self.source, self.index + 2, "*/") orelse return false;
        self.index = @intCast(close + 2);
        return true;
    }

    fn unterminatedFrom(self: *Lexer, start: u32) Token {
        self.index = @intCast(self.source.len);
        return .{ .tag = .invalid, .loc = .{ .start = start, .end = self.index } };
    }

    fn scan(self: *Lexer) Token.Tag {
        if (self.atEnd()) return .eof;
        const c = self.peek(0);
        if (isIdentifierStart(c)) return self.identifierOrKeyword();
        if (std.ascii.isDigit(c)) return self.number();
        if (c == '.' and std.ascii.isDigit(self.peek(1))) return self.number();
        return switch (c) {
            '"' => if (self.peek(1) == '"' and self.peek(2) == '"') self.textBlock() else self.quoted('"', .string_literal),
            '\'' => self.quoted('\'', .char_literal),
            else => self.punctuation(),
        };
    }

    fn identifierOrKeyword(self: *Lexer) Token.Tag {
        const start = self.index;
        self.skipIdentifierParts();
        return Token.keywords.get(self.source[start..self.index]) orelse .identifier;
    }

    fn skipIdentifierParts(self: *Lexer) void {
        while (isIdentifierPart(self.peek(0))) self.index += 1;
    }

    fn number(self: *Lexer) Token.Tag {
        const tag = switch (self.peek(0)) {
            '0' => switch (self.peek(1)) {
                'x', 'X' => self.hexNumber(),
                'b', 'B' => self.binaryNumber(),
                else => self.decimalNumber(),
            },
            else => self.decimalNumber(),
        };
        if (!isIdentifierPart(self.peek(0))) return tag;
        self.skipIdentifierParts();
        return .invalid;
    }

    fn decimalNumber(self: *Lexer) Token.Tag {
        self.skipDigits(std.ascii.isDigit);
        const has_fraction = self.peek(0) == '.' and self.peek(1) != '.';
        if (has_fraction) {
            self.index += 1;
            self.skipDigits(std.ascii.isDigit);
        }
        const has_exponent = self.exponent('e', 'E');
        return self.numberSuffix(has_fraction or has_exponent);
    }

    fn hexNumber(self: *Lexer) Token.Tag {
        self.index += 2;
        self.skipDigits(std.ascii.isHex);
        const has_fraction = self.peek(0) == '.';
        if (has_fraction) {
            self.index += 1;
            self.skipDigits(std.ascii.isHex);
        }
        const has_exponent = self.exponent('p', 'P');
        if (has_fraction and !has_exponent) return .invalid;
        return self.numberSuffix(has_exponent);
    }

    fn binaryNumber(self: *Lexer) Token.Tag {
        self.index += 2;
        self.skipDigits(isBinaryDigit);
        return self.numberSuffix(false);
    }

    fn exponent(self: *Lexer, lower: u8, upper: u8) bool {
        const marker = self.peek(0);
        if (marker != lower and marker != upper) return false;
        self.index += 1;
        if (self.peek(0) == '+' or self.peek(0) == '-') self.index += 1;
        self.skipDigits(std.ascii.isDigit);
        return true;
    }

    fn numberSuffix(self: *Lexer, is_floating: bool) Token.Tag {
        switch (self.peek(0)) {
            'f', 'F', 'd', 'D' => {
                self.index += 1;
                return .floating_literal;
            },
            'l', 'L' => {
                self.index += 1;
                return if (is_floating) .invalid else .integer_literal;
            },
            else => return if (is_floating) .floating_literal else .integer_literal,
        }
    }

    fn skipDigits(self: *Lexer, comptime isDigit: fn (u8) bool) void {
        while (isDigit(self.peek(0)) or self.peek(0) == '_') self.index += 1;
    }

    fn quoted(self: *Lexer, quote: u8, tag: Token.Tag) Token.Tag {
        self.index += 1;
        while (!self.atEnd()) {
            const c = self.peek(0);
            if (c == '\n' or c == '\r') return .invalid;
            self.index += if (c == '\\') 2 else 1;
            if (c == quote) return tag;
        }
        self.index = @intCast(self.source.len);
        return .invalid;
    }

    fn textBlock(self: *Lexer) Token.Tag {
        self.index += 3;
        while (self.peek(0) == ' ' or self.peek(0) == '\t' or self.peek(0) == '\x0c') self.index += 1;
        const opens_line = self.peek(0) == '\n' or self.peek(0) == '\r';
        while (!self.atEnd()) {
            if (self.peek(0) == '\\') {
                self.index += 2;
            } else if (self.peek(0) == '"' and self.peek(1) == '"' and self.peek(2) == '"') {
                self.index += 3;
                return if (opens_line) .text_block else .invalid;
            } else {
                self.index += 1;
            }
        }
        self.index = @intCast(self.source.len);
        return .invalid;
    }

    fn punctuation(self: *Lexer) Token.Tag {
        const c = self.peek(0);
        const n = self.peek(1);
        const tag_and_len: struct { Token.Tag, u32 } = switch (c) {
            '(' => .{ .l_paren, 1 },
            ')' => .{ .r_paren, 1 },
            '{' => .{ .l_brace, 1 },
            '}' => .{ .r_brace, 1 },
            '[' => .{ .l_bracket, 1 },
            ']' => .{ .r_bracket, 1 },
            ';' => .{ .semicolon, 1 },
            ',' => .{ .comma, 1 },
            '@' => .{ .at, 1 },
            '?' => .{ .question_mark, 1 },
            '~' => .{ .tilde, 1 },
            '>' => .{ .greater, 1 },
            '.' => if (n == '.' and self.peek(2) == '.') .{ .ellipsis, 3 } else .{ .period, 1 },
            ':' => if (n == ':') .{ .colon_colon, 2 } else .{ .colon, 1 },
            '=' => if (n == '=') .{ .equal_equal, 2 } else .{ .equal, 1 },
            '!' => if (n == '=') .{ .bang_equal, 2 } else .{ .bang, 1 },
            '<' => switch (n) {
                '=' => .{ .less_equal, 2 },
                '<' => if (self.peek(2) == '=') .{ .shift_left_equal, 3 } else .{ .shift_left, 2 },
                else => .{ .less, 1 },
            },
            '&' => switch (n) {
                '&' => .{ .ampersand_ampersand, 2 },
                '=' => .{ .ampersand_equal, 2 },
                else => .{ .ampersand, 1 },
            },
            '|' => switch (n) {
                '|' => .{ .pipe_pipe, 2 },
                '=' => .{ .pipe_equal, 2 },
                else => .{ .pipe, 1 },
            },
            '+' => switch (n) {
                '+' => .{ .plus_plus, 2 },
                '=' => .{ .plus_equal, 2 },
                else => .{ .plus, 1 },
            },
            '-' => switch (n) {
                '-' => .{ .minus_minus, 2 },
                '=' => .{ .minus_equal, 2 },
                '>' => .{ .arrow, 2 },
                else => .{ .minus, 1 },
            },
            '^' => if (n == '=') .{ .caret_equal, 2 } else .{ .caret, 1 },
            '*' => if (n == '=') .{ .asterisk_equal, 2 } else .{ .asterisk, 1 },
            '/' => if (n == '=') .{ .slash_equal, 2 } else .{ .slash, 1 },
            '%' => if (n == '=') .{ .percent_equal, 2 } else .{ .percent, 1 },
            else => .{ .invalid, 1 },
        };
        self.index += tag_and_len[1];
        return tag_and_len[0];
    }
};

fn isIdentifierStart(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c == '_' or c == '$' or c >= 0x80;
}

fn isIdentifierPart(c: u8) bool {
    return isIdentifierStart(c) or std.ascii.isDigit(c);
}

fn isBinaryDigit(c: u8) bool {
    return c == '0' or c == '1';
}

pub fn tokenize(gpa: std.mem.Allocator, source: []const u8) ![]Token {
    var tokens: std.ArrayList(Token) = .empty;
    errdefer tokens.deinit(gpa);
    var lexer = Lexer.init(source);
    while (true) {
        const token = lexer.next();
        try tokens.append(gpa, token);
        if (token.tag == .eof) return tokens.toOwnedSlice(gpa);
    }
}

fn expectTags(source: []const u8, comptime expected: []const Token.Tag) !void {
    const tokens = try tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    const actual = try std.testing.allocator.alloc(Token.Tag, tokens.len);
    defer std.testing.allocator.free(actual);
    for (tokens, actual) |token, *tag| tag.* = token.tag;
    try std.testing.expectEqualSlices(Token.Tag, expected ++ &[_]Token.Tag{.eof}, actual);
}

fn expectSingle(source: []const u8, expected: Token.Tag) !void {
    var lexer = Lexer.init(source);
    const token = lexer.next();
    try std.testing.expectEqual(expected, token.tag);
    try std.testing.expectEqualStrings(source, token.text(source));
    try std.testing.expectEqual(Token.Tag.eof, lexer.next().tag);
}

test "empty source is just eof" {
    try expectTags("", &.{});
    try expectTags("  \n\t  ", &.{});
}

test "keywords, contextual keywords, and identifiers" {
    try expectTags("public static void main", &.{ .keyword_public, .keyword_static, .keyword_void, .identifier });
    try expectTags("var record yield sealed permits when comptime", &.{ .identifier, .identifier, .identifier, .identifier, .identifier, .identifier, .identifier });
    try expectTags("_ __ $x x$1 _foo", &.{ .underscore, .identifier, .identifier, .identifier, .identifier });
    try expectTags("true false null", &.{ .keyword_true, .keyword_false, .keyword_null });
    try expectTags("caf\xc3\xa9", &.{.identifier});
}

test "every keyword tag is reachable" {
    inline for (comptime std.meta.fieldNames(Token.Tag)) |name| {
        if (comptime std.mem.startsWith(u8, name, "keyword_")) {
            try expectSingle(name["keyword_".len..], @field(Token.Tag, name));
        }
    }
}

test "comments are skipped" {
    try expectTags("a // line\nb /* block\n */ c /** doc */", &.{ .identifier, .identifier, .identifier });
    try expectTags("/* never closed", &.{.invalid});
    try expectTags("a /*/ b", &.{ .identifier, .invalid });
}

test "integer literals" {
    for ([_][]const u8{ "0", "42", "1_000_000", "42L", "0l", "0x1F", "0XcafeBABE", "0x7fff_ffffL", "0b1010", "0B1_0L", "0777" }) |source| {
        try expectSingle(source, .integer_literal);
    }
}

test "floating literals" {
    for ([_][]const u8{ "1.0", "1.", ".5", "1e10", "1E-3", "6.022e+23", "1f", "2.5F", "3d", "1.5D", "0x1.8p3", "0x1P-2f", "1_0.0_1" }) |source| {
        try expectSingle(source, .floating_literal);
    }
}

test "malformed numbers are invalid" {
    try expectSingle("123abc", .invalid);
    try expectSingle("0x1.8", .invalid);
    try expectSingle("1.5L", .invalid);
}

test "numbers next to periods" {
    try expectTags("a[0].length", &.{ .identifier, .l_bracket, .integer_literal, .r_bracket, .period, .identifier });
    try expectTags("1.e5", &.{.floating_literal});
    try expectTags("1..2", &.{ .integer_literal, .period, .floating_literal });
}

test "string and char literals" {
    try expectSingle("\"hello\"", .string_literal);
    try expectSingle("\"\"", .string_literal);
    try expectSingle("\"say \\\"hi\\\"\\n\"", .string_literal);
    try expectSingle("'a'", .char_literal);
    try expectSingle("'\\''", .char_literal);
    try expectSingle("'\\u0041'", .char_literal);
    try expectTags("\"unterminated\nx", &.{ .invalid, .identifier });
    try expectTags("\"never closed", &.{.invalid});
}

test "text blocks" {
    try expectSingle("\"\"\"\n  hello\n  \"world\"\n  \"\"\"", .text_block);
    try expectSingle("\"\"\"   \r\n  a \\\"\"\" b\n\"\"\"", .text_block);
    try expectTags("\"\"\"same line\"\"\"", &.{.invalid});
    try expectTags("\"\"\"\nnever closed", &.{.invalid});
}

test "operators" {
    try expectTags("a += b++ - --c", &.{ .identifier, .plus_equal, .identifier, .plus_plus, .minus, .minus_minus, .identifier });
    try expectTags("x -> y :: z ...", &.{ .identifier, .arrow, .identifier, .colon_colon, .identifier, .ellipsis });
    try expectTags("a <<= 1 << 2 <= 3 < 4", &.{ .identifier, .shift_left_equal, .integer_literal, .shift_left, .integer_literal, .less_equal, .integer_literal, .less, .integer_literal });
    try expectTags("a && b || !c & d | e ^ f", &.{ .identifier, .ampersand_ampersand, .identifier, .pipe_pipe, .bang, .identifier, .ampersand, .identifier, .pipe, .identifier, .caret, .identifier });
    try expectTags("a == b != c = d", &.{ .identifier, .equal_equal, .identifier, .bang_equal, .identifier, .equal, .identifier });
    try expectTags("@Override # `", &.{ .at, .identifier, .invalid, .invalid });
}

test "greater-than is always a single token so generics close cleanly" {
    try expectTags("Map<String, List<Integer>>", &.{ .identifier, .less, .identifier, .comma, .identifier, .less, .identifier, .greater, .greater });
    try expectTags("a >>>= b >= c", &.{ .identifier, .greater, .greater, .greater, .equal, .identifier, .greater, .equal, .identifier });
}

test "token locations cover the lexeme" {
    const source = "int x = 42;";
    var lexer = Lexer.init(source);
    const expected = [_][]const u8{ "int", "x", "=", "42", ";" };
    for (expected) |lexeme| try std.testing.expectEqualStrings(lexeme, lexer.next().text(source));
    try std.testing.expectEqual(Token.Loc{ .start = 11, .end = 11 }, lexer.next().loc);
}
