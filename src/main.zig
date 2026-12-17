const std = @import("std");
const javai = @import("javai");

const usage =
    \\usage: javai <command> [args]
    \\
    \\commands:
    \\  tokens <file>   print the tokens in a .java or .javai file
    \\
;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    var stdout_buffer: [4096]u8 = undefined;
    var stdout_writer: std.Io.File.Writer = .init(.stdout(), init.io, &stdout_buffer);
    const out = &stdout_writer.interface;

    if (args.len == 3 and std.mem.eql(u8, args[1], "tokens")) {
        const source = try std.Io.Dir.cwd().readFileAlloc(init.io, args[2], arena, .unlimited);
        try printTokens(out, source);
    } else {
        try out.writeAll(usage);
        try out.flush();
        std.process.exit(2);
    }
    try out.flush();
}

fn printTokens(out: *std.Io.Writer, source: []const u8) !void {
    var lexer = javai.syntax.Lexer.init(source);
    while (true) {
        const token = lexer.next();
        const at = javai.syntax.location.locate(source, token.loc.start);
        try out.print("{d}:{d}\t{s}\t{s}\n", .{ at.line, at.column, @tagName(token.tag), token.text(source) });
        if (token.tag == .eof) return;
    }
}
