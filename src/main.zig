const std = @import("std");
const javai = @import("javai");

const syntax = javai.syntax;

const usage =
    \\usage: javai <command>
    \\
    \\in a project (a folder with a build.java):
    \\  new <name>               start a project
    \\  run [arguments]          run the program
    \\  check                    look for errors in everything, without running it
    \\  test [name]              run the tests, or the ones with a name like that
    \\  do [task]                run a task from build.java, or list them
    \\
    \\on a single file or folder:
    \\  run <file> [arguments]   run a program, along with the files it uses
    \\  test <file> [name]       run the tests in a file
    \\  check <file or folder>   look for errors, without running it
    \\  tokens <file>            print the tokens in a file
    \\  parse <file>             print the syntax tree of a file
    \\
;

const Command = enum { new, run, check, @"test", do, tokens, parse };

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);

    var stdout_buffer: [8192]u8 = undefined;
    var stdout_writer: std.Io.File.Writer = .initStreaming(.stdout(), init.io, &stdout_buffer);
    const out = &stdout_writer.interface;
    var stderr_buffer: [4096]u8 = undefined;
    var stderr_writer: std.Io.File.Writer = .initStreaming(.stderr(), init.io, &stderr_buffer);
    const err = &stderr_writer.interface;

    const exit_code = try dispatch(init, arena, args[1..], out, err);
    try out.flush();
    try err.flush();
    if (exit_code != 0) std.process.exit(exit_code);
}

fn dispatch(init: std.process.Init, arena: std.mem.Allocator, all: []const [:0]const u8, out: *std.Io.Writer, err: *std.Io.Writer) !u8 {
    const output: javai.run.Output = .{ .out = out, .err = err };
    const args = try arena.alloc([]const u8, all.len);
    for (all, args) |given, *slot| slot.* = given;
    const command = if (args.len > 0) std.meta.stringToEnum(Command, args[0]) else null;
    const path: ?[]const u8 = if (args.len > 1) args[1] else null;
    if (command == .new and args.len == 2) return javai.project.create(arena, init.io, .cwd(), path.?, output);
    if (command == .check and args.len == 2) return javai.run.checkPath(init.gpa, init.io, path.?, output);
    if (command == .run and path != null and javai.sources.isSource(path.?)) return javai.run.runFile(init.gpa, init.io, path.?, args[2..], output);
    if (command == .@"test" and path != null and javai.sources.isSource(path.?) and args.len <= 3) {
        const filter: ?[]const u8 = if (args.len > 2) args[2] else null;
        const resolved = try std.fs.path.resolve(arena, &.{path.?});
        if (try javai.project.Project.around(init.gpa, arena, init.io, resolved, output)) |project| return project.runTestsIn(resolved, filter);
        return javai.run.testFile(init.gpa, init.io, path.?, filter, output);
    }
    if (command == .run or command == .do or (command == .@"test" and args.len <= 2) or (command == .check and args.len == 1)) {
        var project = try javai.project.Project.open(init.gpa, arena, init.io, ".", output) orelse return 1;
        return switch (command.?) {
            .run => project.runProgram(args[1..]),
            .check => project.check(),
            .@"test" => project.runTests(path),
            else => project.do(args[1..]),
        };
    }
    if (command == null or args.len != 2) {
        try err.writeAll(usage);
        return 2;
    }
    const source = std.Io.Dir.cwd().readFileAlloc(init.io, path.?, arena, .unlimited) catch |read_error| {
        try err.print("javai: cannot read {s}: {t}\n", .{ path.?, read_error });
        return 1;
    };
    return switch (command.?) {
        .tokens => printTokens(out, source),
        .parse => printTree(out, err, arena, path.?, source),
        else => unreachable,
    };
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
