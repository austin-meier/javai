const std = @import("std");
const syntax = @import("syntax.zig");
const checker = @import("check/checker.zig");
const lower = @import("vm/lower.zig");
const library = @import("library.zig");
const Vm = @import("vm/vm.zig").Vm;

pub const Output = struct {
    out: *std.Io.Writer,
    err: *std.Io.Writer,
};

pub fn runSource(gpa: std.mem.Allocator, io: std.Io, path: []const u8, source: []const u8, output: Output) !u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const parsed = try syntax.parse(arena, source);
    for (parsed.diagnostics) |diagnostic| try writeDiagnostic(output.err, path, source, diagnostic.span, diagnostic.message);
    if (parsed.diagnostics.len > 0) return 1;

    var sources: std.ArrayList(checker.Source) = .empty;
    for (library.files) |file| {
        const library_unit = try syntax.parse(arena, file.source);
        for (library_unit.diagnostics) |diagnostic| try writeDiagnostic(output.err, file.path, file.source, diagnostic.span, diagnostic.message);
        try sources.append(arena, .{ .path = file.path, .unit = library_unit.unit, .library = true, .text = file.source });
    }
    try sources.append(arena, .{ .path = path, .unit = parsed.unit, .text = source });
    const checked = try checker.check(arena, sources.items, .reachable_library);
    for (checked.diagnostics) |diagnostic| {
        const diagnostic_source = if (std.mem.eql(u8, diagnostic.path, path)) source else libraryText(diagnostic.path);
        try writeDiagnostic(output.err, diagnostic.path, diagnostic_source, diagnostic.span, diagnostic.message);
    }
    if (checked.diagnostics.len > 0) return 1;

    const main = checked.main orelse {
        try output.err.print("{s}: error: no main method found\n", .{path});
        return 1;
    };
    const program = try lower.lower(arena, checked.program, main);
    var vm = try Vm.init(gpa, io, &program, output.out, output.err);
    defer vm.deinit();
    try vm.prepare();
    vm.runMain() catch |err| switch (err) {
        error.JavaThrow => {
            try output.out.flush();
            try vm.writeUncaught(output.err);
            return 1;
        },
        else => return err,
    };
    return 0;
}

fn libraryText(path: []const u8) []const u8 {
    for (library.files) |file| if (std.mem.eql(u8, file.path, path)) return file.source;
    return "";
}

fn writeDiagnostic(w: *std.Io.Writer, path: []const u8, source: []const u8, span: syntax.ast.Span, message: []const u8) !void {
    const at = syntax.location.locate(source, span.start);
    try w.print("{s}:{d}:{d}: error: {s}\n", .{ path, at.line, at.column, message });
}
