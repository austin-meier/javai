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
    \\  deps                     show the dependencies and where they come from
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

const Command = enum { new, run, check, @"test", do, deps, tokens, parse };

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
    const output: javai.run.Output = .{ .out = out, .err = err, .in = .stdin(), .temp_dir = init.environ_map.get("TMPDIR") orelse "/tmp" };
    const args = try arena.alloc([]const u8, all.len);
    for (all, args) |given, *slot| slot.* = given;
    const setup: javai.project.Setup = .{ .gpa = init.gpa, .arena = arena, .io = init.io, .output = output, .home = try javaiHome(init, arena), .environ = try quietGit(init, arena) };
    const command = if (args.len > 0) std.meta.stringToEnum(Command, args[0]) else null;
    const path: ?[]const u8 = if (args.len > 1) args[1] else null;
    if (command == .new and args.len == 2) return javai.project.create(arena, init.io, .cwd(), path.?, output);
    if (command == .check and args.len == 2) return javai.run.checkPath(init.gpa, init.io, path.?, output);
    if (command == .run and path != null and javai.sources.isSource(path.?)) return javai.run.runFile(init.gpa, init.io, path.?, args[2..], output);
    if (command == .@"test" and path != null and javai.sources.isSource(path.?) and args.len <= 3) {
        if (try javai.project.Project.around(setup, path.?)) |found| {
            var project = found;
            return project.perform(.@"test", args[1..]);
        }
        return javai.run.testFile(init.gpa, init.io, path.?, if (args.len > 2) args[2] else null, output);
    }
    if (command == .run or command == .do or command == .@"test" or ((command == .check or command == .deps) and args.len == 1)) {
        var project = try javai.project.Project.open(setup, ".") orelse return 1;
        return switch (command.?) {
            .run => project.perform(.run, args[1..]),
            .check => project.perform(.check, args[1..]),
            .@"test" => project.perform(.@"test", args[1..]),
            .deps => project.showDependencies(),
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

fn javaiHome(init: std.process.Init, arena: std.mem.Allocator) !?[]const u8 {
    if (init.environ_map.get("JAVAI_HOME")) |home| if (home.len > 0) return home;
    const home = init.environ_map.get("HOME") orelse init.environ_map.get("USERPROFILE") orelse return null;
    return try std.fs.path.join(arena, &.{ home, ".javai" });
}

fn quietGit(init: std.process.Init, arena: std.mem.Allocator) !*const std.process.Environ.Map {
    const environ = try arena.create(std.process.Environ.Map);
    environ.* = try init.environ_map.clone(arena);
    try environ.put("GIT_TERMINAL_PROMPT", "0");
    return environ;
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
