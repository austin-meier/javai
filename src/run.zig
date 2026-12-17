const std = @import("std");
const ast = @import("syntax/ast.zig");
const syntax = @import("syntax.zig");
const checker = @import("check/checker.zig");
const lower = @import("vm/lower.zig");
const sources = @import("sources.zig");
const vm_module = @import("vm/vm.zig");
const Vm = vm_module.Vm;

const Allocator = std.mem.Allocator;
const Writer = std.Io.Writer;

pub const Output = struct {
    out: *Writer,
    err: *Writer,
};

pub const Parsed = checker.Source;

pub const Options = struct {
    roots: ?*sources.Roots = null,
    arguments: []const []const u8 = &.{},
    host: ?vm_module.Host = null,
};

pub fn runSource(gpa: Allocator, io: std.Io, path: []const u8, source: []const u8, output: Output) !u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    return runParsed(gpa, arena, io, try parsedSource(arena, path, source, output.err) orelse return 1, .{}, output);
}

pub fn runFile(gpa: Allocator, io: std.Io, given_path: []const u8, arguments: []const []const u8, output: Output) !u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const source = try readSource(arena, io, given_path, output.err) orelse return 1;
    const entry = try entryFor(arena, io, given_path, source, output.err) orelse return 1;
    var roots: sources.Roots = .{ .arena = arena, .io = io, .directories = try arena.dupe([]const u8, &.{entry.root}) };
    const parsed = try parsedSource(arena, entry.path, source, output.err) orelse return 1;
    return runParsed(gpa, arena, io, parsed, .{ .roots = &roots, .arguments = arguments }, output);
}

pub fn checkPath(gpa: Allocator, io: std.Io, given_path: []const u8, output: Output) !u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const single = sources.isSource(given_path);
    const source: ?[]const u8 = if (single) try readSource(arena, io, given_path, output.err) orelse return 1 else null;
    const place: Entry = if (source) |text|
        try entryFor(arena, io, given_path, text, output.err) orelse return 1
    else
        .{ .path = given_path, .root = try projectRoot(arena, io, given_path) };
    const root = place.root;
    var roots: sources.Roots = .{ .arena = arena, .io = io, .directories = try arena.dupe([]const u8, &.{root}) };
    const entry: []const checker.Source = if (source) |text| try arena.dupe(checker.Source, &.{try parsedSource(arena, place.path, text, output.err) orelse return 1}) else &.{};
    if (!single) return checkRoots(arena, io, &roots, output);
    return report(try checker.check(arena, io, entry, .reachable_library, &roots), output);
}

pub fn checkRoots(arena: Allocator, io: std.Io, roots: *sources.Roots, output: Output) !u8 {
    const checked = try checker.check(arena, io, &.{}, .whole_program, roots);
    if (checked.sources.len == 0) {
        try output.err.print("javai: no .java or .javai files in {s}\n", .{try std.mem.join(arena, " or ", roots.directories)});
        return 1;
    }
    return report(checked, output);
}

fn report(checked: checker.Result, output: Output) !u8 {
    try writeDiagnostics(output.err, checked);
    if (checked.diagnostics.len > 0) return 1;
    try output.out.print("{d} file{s}, no errors\n", .{ checked.sources.len, if (checked.sources.len == 1) "" else "s" });
    return 0;
}

pub fn runParsed(gpa: Allocator, arena: Allocator, io: std.Io, entry: Parsed, options: Options, output: Output) !u8 {
    const checked = try checker.check(arena, io, &.{entry}, .reachable_library, options.roots);
    try writeDiagnostics(output.err, checked);
    if (checked.diagnostics.len > 0) return 1;

    const main = checked.main orelse {
        try output.err.print("{s}: error: no main method found\n", .{entry.path});
        return 1;
    };
    const program = try lower.lower(arena, checked.program, main);
    var vm = try Vm.init(gpa, io, &program, output.out, output.err);
    defer vm.deinit();
    vm.host = options.host;
    try vm.prepare();
    vm.runMain(options.arguments) catch |err| switch (err) {
        error.JavaThrow => {
            try output.out.flush();
            if (std.mem.eql(u8, vm.thrownClass(), "javai.build.BuildFailed")) {
                try output.err.print("javai: {f}\n", .{std.unicode.fmtUtf16Le(vm.thrownMessage())});
            } else try vm.writeUncaught(output.err);
            return 1;
        },
        else => return err,
    };
    return 0;
}

fn readSource(arena: Allocator, io: std.Io, path: []const u8, err: *Writer) !?[]const u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, arena, .unlimited) catch |read_error| {
        try err.print("javai: cannot read {s}: {t}\n", .{ path, read_error });
        return null;
    };
}

pub fn readParsed(arena: Allocator, io: std.Io, path: []const u8, err: *Writer) !?Parsed {
    return parsedSource(arena, path, try readSource(arena, io, path, err) orelse return null, err);
}

fn parsedSource(arena: Allocator, path: []const u8, text: []const u8, err: *Writer) !?checker.Source {
    const parsed = try syntax.parse(arena, text);
    for (parsed.diagnostics) |diagnostic| try writeDiagnostic(err, path, text, diagnostic.span, diagnostic.message);
    return if (parsed.diagnostics.len > 0) null else .{ .path = path, .unit = parsed.unit, .text = text };
}

const Entry = struct {
    path: []const u8,
    root: []const u8,
};

fn entryFor(arena: Allocator, io: std.Io, given_path: []const u8, text: []const u8, err: *Writer) !?Entry {
    const path = try std.fs.path.resolve(arena, &.{given_path});
    const declared = (try syntax.parse(arena, text)).unit.package orelse return .{ .path = path, .root = sources.rootOf(path, "").? };
    const parts = declared.name.parts;
    const names = try arena.alloc([]const u8, parts.len);
    for (parts, names) |part, *name| name.* = part.text;
    const package = try std.mem.join(arena, ".", names);
    if (sources.rootOf(path, package)) |root| return .{ .path = path, .root = root };
    const absolute = std.Io.Dir.cwd().realPathFileAlloc(io, path, arena) catch path;
    if (sources.rootOf(absolute, package)) |root| return .{ .path = absolute, .root = root };
    const folder = try std.mem.join(arena, "/", names);
    const span: ast.Span = .{ .start = parts[0].span.start, .end = parts[parts.len - 1].span.end };
    try writeDiagnostic(err, path, text, span, try std.fmt.allocPrint(arena, "a file in package {s} has to be in a folder called {s}", .{ package, folder }));
    return null;
}

fn projectRoot(arena: Allocator, io: std.Io, path: []const u8) ![]const u8 {
    const nested = if (std.mem.eql(u8, path, ".")) "src" else try std.fs.path.join(arena, &.{ path, "src" });
    std.Io.Dir.cwd().access(io, nested, .{}) catch return path;
    return nested;
}

fn writeDiagnostics(w: *Writer, checked: checker.Result) !void {
    for (checked.diagnostics) |diagnostic| try writeDiagnostic(w, diagnostic.path, checked.textOf(diagnostic.path), diagnostic.span, diagnostic.message);
}

fn writeDiagnostic(w: *Writer, path: []const u8, source: []const u8, span: ast.Span, message: []const u8) !void {
    const at = syntax.location.locate(source, span.start);
    try w.print("{s}:{d}:{d}: error: {s}\n", .{ path, at.line, at.column, message });
}
