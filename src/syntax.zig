pub const ast = @import("syntax/ast.zig");
pub const codec = @import("syntax/codec.zig");
pub const lexer = @import("syntax/lexer.zig");
pub const location = @import("syntax/location.zig");
pub const parser = @import("syntax/parser.zig");
pub const sexpr = @import("syntax/sexpr.zig");
pub const Token = lexer.Token;
pub const Lexer = lexer.Lexer;
pub const parse = parser.parse;

test {
    _ = @import("syntax/parser_test.zig");
}
