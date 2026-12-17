const std = @import("std");
const javai = @import("javai");

const syntax = javai.syntax;

const usage =
    \\usage: javai <command> [args]
    \\
    \\commands:
    \\  tokens <file>   print the tokens in a .java or .javai file
    \\  parse <file>    print the syntax tree of a .java or .javai file
    \\
;

const Command = enum { tokens, parse };

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    var stdout_buffer: [4096]u8 = undefined;
    var stdout_writer: std.Io.File.Writer = .init(.stdout(), init.io, &stdout_buffer);
    const out = &stdout_writer.interface;

    const command = if (args.len == 3) std.meta.stringToEnum(Command, args[1]) else null;
    const exit_code: u8 = if (command) |chosen| blk: {
        const path = args[2];
        const source = try std.Io.Dir.cwd().readFileAlloc(init.io, path, arena, .unlimited);
        break :blk switch (chosen) {
            .tokens => try printTokens(out, source),
            .parse => try printTree(out, arena, path, source),
        };
    } else blk: {
        try out.writeAll(usage);
        break :blk 2;
    };
    try out.flush();
    if (exit_code != 0) std.process.exit(exit_code);
}

fn printTokens(out: *std.Io.Writer, source: []const u8) !u8 {
    var lexer = syntax.Lexer.init(source);
    while (true) {
        const token = lexer.next();
        const at = syntax.location.locate(source, token.loc.start);
        try out.print("{d}:{d}\t{s}\t{s}\n", .{ at.line, at.column, @tagName(token.tag), token.text(source) });
        if (token.tag == .eof) return 0;
    }
}

fn printTree(out: *std.Io.Writer, arena: std.mem.Allocator, path: []const u8, source: []const u8) !u8 {
    const result = try syntax.parse(arena, source);
    try syntax.sexpr.writeUnit(out, result.unit);
    try out.writeByte('\n');
    for (result.diagnostics) |diagnostic| {
        const at = syntax.location.locate(source, diagnostic.span.start);
        try out.print("{s}:{d}:{d}: error: {s}\n", .{ path, at.line, at.column, diagnostic.message });
    }
    return if (result.diagnostics.len == 0) 0 else 1;
}
