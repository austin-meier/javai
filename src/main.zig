const std = @import("std");
const javai = @import("javai");

const syntax = javai.syntax;

const usage =
    \\usage: javai <command> <file>
    \\
    \\commands:
    \\  run <file>      run a .java or .javai file
    \\  tokens <file>   print the tokens in a .java or .javai file
    \\  parse <file>    print the syntax tree of a .java or .javai file
    \\
;

const Command = enum { run, tokens, parse };

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    var stdout_buffer: [8192]u8 = undefined;
    var stdout_writer: std.Io.File.Writer = .initStreaming(.stdout(), init.io, &stdout_buffer);
    const out = &stdout_writer.interface;
    var stderr_buffer: [4096]u8 = undefined;
    var stderr_writer: std.Io.File.Writer = .initStreaming(.stderr(), init.io, &stderr_buffer);
    const err = &stderr_writer.interface;

    const command = if (args.len == 3) std.meta.stringToEnum(Command, args[1]) else null;
    const exit_code: u8 = if (command) |chosen| blk: {
        const path = args[2];
        const source = std.Io.Dir.cwd().readFileAlloc(init.io, path, arena, .unlimited) catch |read_error| {
            try err.print("javai: cannot read {s}: {t}\n", .{ path, read_error });
            break :blk 1;
        };
        break :blk switch (chosen) {
            .run => try javai.run.runSource(init.gpa, init.io, path, source, .{ .out = out, .err = err }),
            .tokens => try printTokens(out, source),
            .parse => try printTree(out, err, arena, path, source),
        };
    } else blk: {
        try err.writeAll(usage);
        break :blk 2;
    };
    try out.flush();
    try err.flush();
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

fn printTree(out: *std.Io.Writer, err: *std.Io.Writer, arena: std.mem.Allocator, path: []const u8, source: []const u8) !u8 {
    const result = try syntax.parse(arena, source);
    try syntax.sexpr.writeUnit(out, result.unit);
    try out.writeByte('\n');
    for (result.diagnostics) |diagnostic| {
        const at = syntax.location.locate(source, diagnostic.span.start);
        try err.print("{s}:{d}:{d}: error: {s}\n", .{ path, at.line, at.column, diagnostic.message });
    }
    return if (result.diagnostics.len == 0) 0 else 1;
}
