const std = @import("std");

const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;

pub fn exists(io: std.Io, path: []const u8) bool {
    Dir.cwd().access(io, path, .{}) catch return false;
    return true;
}

pub fn savedHash(arena: Allocator, io: std.Io, path: []const u8) Allocator.Error!?[]const u8 {
    return Dir.cwd().readFileAlloc(io, try hashPath(arena, path), arena, .unlimited) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => null,
    };
}

pub fn install(arena: Allocator, io: std.Io, path: []const u8, filler: anytype) ![]const u8 {
    const partial = try std.fmt.allocPrint(arena, "{s}.partial", .{path});
    Dir.cwd().deleteTree(io, partial) catch {};
    try Dir.cwd().createDirPath(io, partial);
    const sha256 = filled: {
        var target = try Dir.cwd().openDir(io, partial, .{});
        defer target.close(io);
        break :filled try filler.fill(io, target);
    };
    Dir.cwd().rename(partial, Dir.cwd(), path, io) catch |err| if (!exists(io, path)) return err;
    try Dir.cwd().writeFile(io, .{ .sub_path = try hashPath(arena, path), .data = sha256 });
    return sha256;
}

pub fn writeEntry(io: std.Io, target: Dir, name: []const u8, data: []const u8) !void {
    if (!staysInside(name)) return error.UnsafePath;
    if (std.fs.path.dirname(name)) |folder| try target.createDirPath(io, folder);
    try target.writeFile(io, .{ .sub_path = name, .data = data });
}

pub fn staysInside(path: []const u8) bool {
    if (path.len == 0 or std.fs.path.isAbsolute(path)) return false;
    var parts = std.mem.splitAny(u8, path, "/\\");
    while (parts.next()) |part| if (std.mem.eql(u8, part, "..")) return false;
    return true;
}

fn hashPath(arena: Allocator, path: []const u8) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(arena, "{s}.sha256", .{path});
}

test "archives can't write outside their folder" {
    try std.testing.expect(staysInside("src/a/B.java"));
    try std.testing.expect(!staysInside("../x") and !staysInside("/etc/passwd") and !staysInside("a/../../b") and !staysInside("a\\..\\b"));
}

test "a folder is installed whole, with its hash next to it" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = std.testing.io;
    var scratch = std.testing.tmpDir(.{});
    defer scratch.cleanup();
    const root = try scratch.dir.realPathFileAlloc(io, ".", arena);
    const path = try std.fs.path.join(arena, &.{ root, "lib" });
    const Filler = struct {
        fn fill(_: @This(), filler_io: std.Io, target: Dir) ![]const u8 {
            try writeEntry(filler_io, target, "a/B.java", "class B {}");
            return "cafe";
        }
    };
    try std.testing.expectEqualStrings("cafe", try install(arena, io, path, Filler{}));
    try std.testing.expectEqualStrings("cafe", (try savedHash(arena, io, path)).?);
    try std.testing.expect(exists(io, try std.fs.path.join(arena, &.{ path, "a", "B.java" })));
    try std.testing.expect(!exists(io, try std.fs.path.join(arena, &.{ root, "lib.partial" })));
    try std.testing.expectEqual(null, try savedHash(arena, io, try std.fs.path.join(arena, &.{ root, "missing" })));
}

test "an entry that climbs out of its folder is refused" {
    var scratch = std.testing.tmpDir(.{});
    defer scratch.cleanup();
    try std.testing.expectError(error.UnsafePath, writeEntry(std.testing.io, scratch.dir, "../escape", ""));
}
