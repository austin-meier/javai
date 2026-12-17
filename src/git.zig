const std = @import("std");

const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;

pub const Error = error{ GitFailed, OutOfMemory };

pub const Cache = struct {
    arena: Allocator,
    io: std.Io,
    home: []const u8,
    directory: []const u8,
    environ: ?*const std.process.Environ.Map,
    out: *std.Io.Writer,
    problem: []const u8 = "",

    pub const Tree = struct {
        commit: []const u8,
        path: []const u8,
        sha256: []const u8,
    };

    fn fail(cache: *Cache, comptime format: []const u8, args: anytype) Error {
        cache.problem = try std.fmt.allocPrint(cache.arena, format, args);
        return error.GitFailed;
    }

    fn folderFor(cache: *const Cache, url: []const u8) Allocator.Error![]const u8 {
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(url, &digest, .{});
        const hex = std.fmt.bytesToHex(digest[0..8].*, .lower);
        const name = try std.fmt.allocPrint(cache.arena, "{s}-{s}", .{ try safeName(cache.arena, url), hex });
        return std.fs.path.join(cache.arena, &.{ cache.home, "git", name });
    }

    pub fn identity(cache: *const Cache, url: []const u8) Allocator.Error![]const u8 {
        if (url.len == 0 or url[0] != '.') return identityOf(cache.arena, url);
        const path = try std.fs.path.join(cache.arena, &.{ cache.directory, url });
        const absolute = Dir.cwd().realPathFileAlloc(cache.io, path, cache.arena) catch return identityOf(cache.arena, url);
        return identityOf(cache.arena, absolute);
    }

    pub fn treePath(cache: *const Cache, url: []const u8, commit: []const u8) Allocator.Error![]const u8 {
        return std.fs.path.join(cache.arena, &.{ try cache.folderFor(url), commit });
    }

    pub fn has(cache: *const Cache, path: []const u8) bool {
        Dir.cwd().access(cache.io, path, .{}) catch return false;
        return true;
    }

    pub fn fetch(cache: *Cache, url: []const u8, wanted: []const u8) Error!Tree {
        if (url.len == 0 or url[0] == '-') return cache.fail("{s} isn't a git address", .{url});
        const folder = try cache.folderFor(url);
        const db = try std.fs.path.join(cache.arena, &.{ folder, "db" });
        if (!isCommit(wanted)) return cache.rejectName(url, wanted);
        if (!cache.has(db)) {
            Dir.cwd().createDirPath(cache.io, folder) catch |err| return cache.fail("can't create {s}: {s}", .{ folder, @errorName(err) });
            if (!try cache.succeeds(&.{ "init", "--quiet", "--bare", db })) return cache.fail("can't create {s}", .{db});
        }
        const commit = try cache.find(db, wanted) orelse blk: {
            try cache.announce(url, wanted);
            const direct = wanted.len == 40 and try cache.succeeds(&.{ "--git-dir", db, "fetch", "--quiet", "--no-tags", "--depth", "1", url, wanted });
            if (!direct) try cache.fetchAll(db, url);
            break :blk try cache.find(db, wanted) orelse return cache.fail("{s} has no commit {s}", .{ url, wanted });
        };
        if (wanted.len == 40 and !std.mem.eql(u8, wanted, commit)) return cache.fail("{s} is the hash of a tag; the commit it points at is {s}", .{ short(wanted), commit });
        const path = try std.fs.path.join(cache.arena, &.{ folder, commit });
        const sha256 = if (cache.has(path)) try cache.savedHash(path) else try cache.extract(db, commit, path);
        return .{ .commit = commit, .path = path, .sha256 = sha256 };
    }

    fn rejectName(cache: *Cache, url: []const u8, name: []const u8) Error {
        const listed = try cache.git(&.{ "ls-remote", "--", url, name });
        const current = if (listed.term.success() and listed.stdout.len >= 40) listed.stdout[0..40] else null;
        if (current) |commit| return cache.fail("{s} can move, so pin the commit it's at now: {s}", .{ name, commit });
        return cache.fail("{s} isn't a commit; use at least 7 characters of its hash", .{name});
    }

    fn announce(cache: *Cache, url: []const u8, commit: []const u8) Error!void {
        cache.out.print("fetching {s} {s}\n", .{ try cache.identity(url), short(commit) }) catch return error.GitFailed;
        cache.out.flush() catch return error.GitFailed;
    }

    fn fetchAll(cache: *Cache, db: []const u8, url: []const u8) Error!void {
        const shallow = cache.has(try std.fs.path.join(cache.arena, &.{ db, "shallow" }));
        const refs = "+refs/*:refs/remotes/origin/*";
        const result = if (shallow)
            try cache.git(&.{ "--git-dir", db, "fetch", "--quiet", "--no-tags", "--unshallow", url, refs })
        else
            try cache.git(&.{ "--git-dir", db, "fetch", "--quiet", "--no-tags", url, refs });
        if (!result.term.success()) return cache.fail("can't fetch {s}: {s}", .{ url, reason(result.stderr) });
    }

    fn find(cache: *Cache, db: []const u8, wanted: []const u8) Error!?[]const u8 {
        const result = try cache.git(&.{ "--git-dir", db, "rev-parse", "--verify", "--quiet", "--end-of-options", try std.fmt.allocPrint(cache.arena, "{s}^{{commit}}", .{wanted}) });
        const commit = std.mem.trim(u8, result.stdout, "\n");
        return if (result.term.success() and commit.len == 40) commit else null;
    }

    pub fn newest(cache: *Cache, url: []const u8, a: []const u8, b: []const u8) Error!?[]const u8 {
        const db = try std.fs.path.join(cache.arena, &.{ try cache.folderFor(url), "db" });
        try cache.fetchAll(db, url);
        if (try cache.succeeds(&.{ "--git-dir", db, "merge-base", "--is-ancestor", a, b })) return b;
        if (try cache.succeeds(&.{ "--git-dir", db, "merge-base", "--is-ancestor", b, a })) return a;
        return null;
    }

    fn extract(cache: *Cache, db: []const u8, commit: []const u8, path: []const u8) Error![]const u8 {
        const archive = try cache.git(&.{ "--git-dir", db, "archive", "--format=tar", commit });
        if (!archive.term.success()) return cache.fail("can't read {s}: {s}", .{ commit, reason(archive.stderr) });
        const partial = try std.fmt.allocPrint(cache.arena, "{s}.partial", .{path});
        Dir.cwd().deleteTree(cache.io, partial) catch {};
        const sha256 = cache.unpack(archive.stdout, partial) catch |err| return cache.fail("can't unpack {s}: {s}", .{ commit, @errorName(err) });
        Dir.cwd().rename(partial, Dir.cwd(), path, cache.io) catch |err| if (!cache.has(path)) return cache.fail("can't write {s}: {s}", .{ path, @errorName(err) });
        Dir.cwd().writeFile(cache.io, .{ .sub_path = try hashPath(cache.arena, path), .data = sha256 }) catch |err| return cache.fail("can't write {s}: {s}", .{ path, @errorName(err) });
        return sha256;
    }

    fn unpack(cache: *Cache, archive: []const u8, path: []const u8) ![]const u8 {
        try Dir.cwd().createDirPath(cache.io, path);
        var target = try Dir.cwd().openDir(cache.io, path, .{});
        defer target.close(cache.io);
        var reader: std.Io.Reader = .fixed(archive);
        var name_buffer: [std.fs.max_path_bytes]u8 = undefined;
        var link_buffer: [std.fs.max_path_bytes]u8 = undefined;
        var entries: std.tar.Iterator = .init(&reader, .{ .file_name_buffer = &name_buffer, .link_name_buffer = &link_buffer });
        var hash: std.crypto.hash.sha2.Sha256 = .init(.{});
        while (try entries.next()) |entry| {
            if (entry.kind != .file) continue;
            if (!staysInside(entry.name)) return error.UnsafePath;
            var content: std.Io.Writer.Allocating = .init(cache.arena);
            try entries.streamRemaining(entry, &content.writer);
            const name = try cache.arena.dupe(u8, entry.name);
            if (std.fs.path.dirname(name)) |folder| try target.createDirPath(cache.io, folder);
            try target.writeFile(cache.io, .{ .sub_path = name, .data = content.written() });
            hash.update(name);
            hash.update(&std.mem.toBytes(std.mem.nativeToLittle(u64, entry.size)));
            hash.update(content.written());
        }
        return cache.arena.dupe(u8, &std.fmt.bytesToHex(hash.finalResult(), .lower));
    }

    pub fn savedHash(cache: *Cache, path: []const u8) Error![]const u8 {
        return Dir.cwd().readFileAlloc(cache.io, try hashPath(cache.arena, path), cache.arena, .unlimited) catch
            cache.fail("{s} is incomplete; delete it and try again", .{path});
    }

    fn succeeds(cache: *Cache, arguments: []const []const u8) Error!bool {
        return (try cache.git(arguments)).term.success();
    }

    fn git(cache: *Cache, arguments: []const []const u8) Error!std.process.RunResult {
        const argv = try std.mem.concat(cache.arena, []const u8, &.{ &.{"git"}, arguments });
        return std.process.run(cache.arena, cache.io, .{ .argv = argv, .cwd = .{ .path = cache.directory }, .environ_map = cache.environ }) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.FileNotFound => cache.fail("git isn't installed", .{}),
            else => cache.fail("can't run git: {s}", .{@errorName(err)}),
        };
    }
};

fn hashPath(arena: Allocator, path: []const u8) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(arena, "{s}.sha256", .{path});
}

fn reason(text: []const u8) []const u8 {
    var lines = std.mem.tokenizeScalar(u8, text, '\n');
    var last: []const u8 = "git didn't say why";
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, line, "fatal: ")) return line["fatal: ".len..];
        last = line;
    }
    return last;
}

fn isCommit(text: []const u8) bool {
    if (text.len < 7 or text.len > 40) return false;
    for (text) |byte| if (!std.ascii.isHex(byte) or std.ascii.isUpper(byte)) return false;
    return true;
}

pub fn short(commit: []const u8) []const u8 {
    return commit[0..@min(commit.len, 7)];
}

pub fn staysInside(path: []const u8) bool {
    if (path.len == 0 or std.fs.path.isAbsolute(path)) return false;
    var parts = std.mem.splitAny(u8, path, "/\\");
    while (parts.next()) |part| if (std.mem.eql(u8, part, "..")) return false;
    return true;
}

pub fn nameOf(url: []const u8, folder: []const u8) []const u8 {
    const path = if (folder.len > 0) std.mem.trimEnd(u8, folder, "/") else trimmedUrl(url);
    return path[if (std.mem.lastIndexOfAny(u8, path, "/:\\")) |at| at + 1 else 0..];
}

fn safeName(arena: Allocator, url: []const u8) Allocator.Error![]const u8 {
    const trimmed = trimmedUrl(url);
    const base = trimmed[if (std.mem.lastIndexOfAny(u8, trimmed, "/:\\")) |at| at + 1 else 0..];
    const name = try arena.dupe(u8, if (base.len == 0) "repo" else base);
    for (name) |*byte| if (!std.ascii.isAlphanumeric(byte.*) and byte.* != '-' and byte.* != '_') {
        byte.* = '-';
    };
    return name;
}

fn trimmedUrl(url: []const u8) []const u8 {
    const slashless = std.mem.trimEnd(u8, url, "/");
    return if (std.mem.endsWith(u8, slashless, ".git")) slashless[0 .. slashless.len - 4] else slashless;
}

pub fn identityOf(arena: Allocator, url: []const u8) Allocator.Error![]const u8 {
    var rest = trimmedUrl(url);
    const scheme = std.mem.indexOf(u8, rest, "://");
    if (scheme) |at| {
        if (std.mem.eql(u8, rest[0..at], "file")) return arena.dupe(u8, rest[at + 3 ..]);
        rest = rest[at + 3 ..];
    } else if (std.mem.indexOfScalar(u8, rest, ':') == null) return arena.dupe(u8, rest);
    const host_end = std.mem.indexOfAny(u8, rest, "/:") orelse rest.len;
    if (std.mem.indexOfScalar(u8, rest[0..host_end], '@')) |at| return joinHost(arena, rest[at + 1 .. host_end], rest[host_end..]);
    return joinHost(arena, rest[0..host_end], rest[host_end..]);
}

fn joinHost(arena: Allocator, host: []const u8, tail: []const u8) Allocator.Error![]const u8 {
    const path = std.mem.trimStart(u8, tail, ":/");
    return std.fmt.allocPrint(arena, "{s}/{s}", .{ try std.ascii.allocLowerString(arena, host), path });
}

test "the same repository has one identity however it's written" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for ([_][]const u8{ "https://github.com/acme/money", "https://GitHub.com/acme/money.git/", "git@github.com:acme/money.git", "ssh://git@github.com/acme/money" }) |url| {
        try std.testing.expectEqualStrings("github.com/acme/money", try identityOf(arena, url));
    }
    try std.testing.expectEqualStrings("/tmp/money", try identityOf(arena, "file:///tmp/money"));
    try std.testing.expectEqualStrings("../money", try identityOf(arena, "../money"));
    try std.testing.expectEqualStrings("money", try safeName(arena, "git@github.com:acme/money.git"));
    try std.testing.expectEqualStrings("money", nameOf("git@github.com:acme/money.git", ""));
    try std.testing.expectEqualStrings("core", nameOf("https://github.com/acme/money", "modules/core"));
    try std.testing.expectEqualStrings("--", try safeName(arena, "https://x/.."));
}

test "only commit hashes count as pinned" {
    try std.testing.expect(isCommit("a1b2c3d") and isCommit("0123456789abcdef0123456789abcdef01234567"));
    try std.testing.expect(!isCommit("main") and !isCommit("a1b2c3") and !isCommit("v1.2.3") and !isCommit("--upload-pack=x"));
}

test "archives can't write outside their folder" {
    try std.testing.expect(staysInside("src/a/B.java"));
    try std.testing.expect(!staysInside("../x") and !staysInside("/etc/passwd") and !staysInside("a/../../b") and !staysInside("a\\..\\b"));
}
