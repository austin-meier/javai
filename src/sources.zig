const std = @import("std");

const Allocator = std.mem.Allocator;
const Io = std.Io;

pub const File = struct {
    path: []const u8,
    name: []const u8,
    text: ?[]const u8 = null,
    loaded: bool = false,
    dependency: bool = false,
};

pub const Package = struct {
    files: []File,
    info: ?*File = null,
    complete: bool = false,
};

pub const Roots = struct {
    arena: Allocator,
    io: Io,
    directories: []const []const u8,
    project: ?[]const u8 = null,
    inputs: []const []const u8 = &.{},
    dependencies: []const []const u8 = &.{},
    packages: std.StringHashMapUnmanaged(*Package) = .empty,

    pub fn package(roots: *Roots, name: []const u8) Allocator.Error!*Package {
        if (roots.packages.get(name)) |known| return known;
        var files: std.ArrayList(File) = .empty;
        for ([_][]const []const u8{ roots.directories, roots.dependencies }, 0..) |directories, kind| for (directories) |directory| {
            const below = try roots.arena.dupe(u8, name);
            std.mem.replaceScalar(u8, below, '.', std.fs.path.sep);
            const path = if (name.len == 0) directory else try std.fs.path.join(roots.arena, &.{ directory, below });
            const first = files.items.len;
            try roots.list(path, &files);
            for (files.items[first..]) |*file| file.dependency = kind == 1;
            std.mem.sort(File, files.items[first..], {}, fileBefore);
        };
        const found = try roots.arena.create(Package);
        found.* = .{ .files = files.items };
        for (found.files) |*file| if (found.info == null and std.mem.eql(u8, file.name, "package-info")) {
            found.info = file;
        };
        try roots.packages.put(roots.arena, try roots.arena.dupe(u8, name), found);
        return found;
    }

    fn list(roots: *Roots, path: []const u8, files: *std.ArrayList(File)) Allocator.Error!void {
        var directory = Io.Dir.cwd().openDir(roots.io, path, .{ .iterate = true }) catch return;
        defer directory.close(roots.io);
        var entries = directory.iterate();
        while (entries.next(roots.io) catch null) |entry| {
            if (entry.kind == .directory or !isSource(entry.name)) continue;
            try files.append(roots.arena, .{
                .path = try joined(roots.arena, path, entry.name),
                .name = try roots.arena.dupe(u8, std.fs.path.stem(entry.name)),
            });
        }
    }

    pub fn text(roots: *Roots, file: *File) Allocator.Error!?[]const u8 {
        if (file.text == null) file.text = Io.Dir.cwd().readFileAlloc(roots.io, file.path, roots.arena, .unlimited) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return null,
        };
        return file.text;
    }

    pub fn packageNames(roots: *Roots) Allocator.Error![]const []const u8 {
        var names: std.ArrayList([]const u8) = .empty;
        for (roots.directories) |directory| try roots.appendPackages(directory, "", &names);
        std.mem.sort([]const u8, names.items, {}, textBefore);
        return names.items;
    }

    fn appendPackages(roots: *Roots, path: []const u8, name: []const u8, names: *std.ArrayList([]const u8)) Allocator.Error!void {
        for (names.items) |existing| {
            if (std.mem.eql(u8, existing, name)) break;
        } else try names.append(roots.arena, name);
        var directory = Io.Dir.cwd().openDir(roots.io, path, .{ .iterate = true }) catch return;
        defer directory.close(roots.io);
        var entries = directory.iterate();
        while (entries.next(roots.io) catch null) |entry| {
            if (entry.kind != .directory or !isPackageName(entry.name)) continue;
            const inner = if (name.len == 0) try roots.arena.dupe(u8, entry.name) else try std.fmt.allocPrint(roots.arena, "{s}.{s}", .{ name, entry.name });
            try roots.appendPackages(try joined(roots.arena, path, entry.name), inner, names);
        }
    }
};

fn joined(arena: Allocator, path: []const u8, name: []const u8) Allocator.Error![]const u8 {
    return if (std.mem.eql(u8, path, ".")) arena.dupe(u8, name) else std.fs.path.join(arena, &.{ path, name });
}

pub fn isSource(name: []const u8) bool {
    return std.mem.endsWith(u8, name, ".java") or std.mem.endsWith(u8, name, ".javai");
}

fn isPackageName(name: []const u8) bool {
    if (name.len == 0 or std.ascii.isDigit(name[0])) return false;
    for (name) |byte| if (!std.ascii.isAlphanumeric(byte) and byte != '_' and byte < 0x80) return false;
    return true;
}

fn fileBefore(_: void, a: File, b: File) bool {
    return textBefore({}, a.path, b.path);
}

fn textBefore(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

pub fn rootOf(path: []const u8, package: []const u8) ?[]const u8 {
    var directory = std.fs.path.dirname(path) orelse ".";
    if (package.len == 0) return directory;
    var segments = std.mem.splitBackwardsScalar(u8, package, '.');
    while (segments.next()) |segment| {
        if (!std.mem.eql(u8, std.fs.path.basename(directory), segment)) return null;
        directory = std.fs.path.dirname(directory) orelse if (std.fs.path.isAbsolute(directory)) "/" else ".";
    }
    return directory;
}

test "the source root sits above the package folders" {
    try std.testing.expectEqualStrings("src", rootOf("src/com/acme/App.java", "com.acme").?);
    try std.testing.expectEqualStrings(".", rootOf("com/acme/App.java", "com.acme").?);
    try std.testing.expectEqualStrings(".", rootOf("App.java", "").?);
    try std.testing.expectEqualStrings("/work", rootOf("/work/com/App.java", "com").?);
    try std.testing.expectEqual(null, rootOf("src/com/other/App.java", "com.acme"));
    try std.testing.expectEqual(null, rootOf("App.java", "com"));
}

test "only names that can be packages are searched" {
    try std.testing.expect(isPackageName("acme") and isPackageName("a_1"));
    try std.testing.expect(!isPackageName(".git") and !isPackageName("node-modules") and !isPackageName("1x"));
}
