const std = @import("std");
const git = @import("git.zig");

const Allocator = std.mem.Allocator;

pub const Request = struct {
    name: []const u8,
    url: []const u8,
    commit: []const u8,
    folder: []const u8 = "",
    forTests: bool = false,
};

pub const Resolved = struct {
    name: []const u8,
    url: []const u8,
    commit: []const u8,
    folder: []const u8,
    sha256: []const u8,
    sources: []const []const u8,
    needs: []const Request,
    onlyForTests: bool,
};

pub const Lock = struct {
    requested: []const Request,
    resolved: []const Resolved,
};

pub const Library = struct {
    sources: []const []const u8,
    needs: []const Request,
};

pub const Reader = struct {
    context: *anyopaque,
    read: *const fn (context: *anyopaque, name: []const u8, directory: []const u8) anyerror!?Library,
};

pub const Resolver = struct {
    arena: Allocator,
    cache: *git.Cache,
    reader: Reader,
    chosen: std.StringArrayHashMapUnmanaged(Choice) = .empty,
    changed: bool = false,

    const Choice = struct {
        commit: []const u8,
        pinned: bool,
        wanted_by: []const u8,
    };

    const Visit = struct {
        request: Request,
        wanted_by: []const u8,
        for_tests: bool,
    };

    pub fn resolve(resolver: *Resolver, root: []const u8, requested: []const Request) ![]const Resolved {
        for (requested) |request| {
            const key = try keyOf(resolver.cache, request);
            const commit = (try resolver.cache.fetch(request.url, request.commit)).commit;
            const entry = try resolver.chosen.getOrPut(resolver.arena, key);
            if (entry.found_existing and !std.mem.eql(u8, entry.value_ptr.commit, commit)) {
                return resolver.fail("build.java asks for {s} twice, at {s} and {s}", .{ key, git.short(entry.value_ptr.commit), git.short(commit) });
            }
            entry.value_ptr.* = .{ .commit = commit, .pinned = true, .wanted_by = root };
        }
        while (true) {
            resolver.changed = false;
            const found = try resolver.walk(root, requested);
            if (!resolver.changed) return found;
        }
    }

    fn fail(resolver: *Resolver, comptime format: []const u8, args: anytype) error{ GitFailed, OutOfMemory } {
        resolver.cache.problem = try std.fmt.allocPrint(resolver.arena, format, args);
        return error.GitFailed;
    }

    fn walk(resolver: *Resolver, root: []const u8, requested: []const Request) ![]const Resolved {
        const arena = resolver.arena;
        var found: std.StringArrayHashMapUnmanaged(Resolved) = .empty;
        var queue: std.ArrayList(Visit) = .empty;
        for (requested) |request| if (!request.forTests) try queue.append(arena, .{ .request = request, .wanted_by = root, .for_tests = false });
        for (requested) |request| if (request.forTests) try queue.append(arena, .{ .request = request, .wanted_by = root, .for_tests = true });
        var next: usize = 0;
        while (next < queue.items.len) : (next += 1) {
            const visit = queue.items[next];
            const key = try keyOf(resolver.cache, visit.request);
            const commit = try resolver.choose(key, visit) orelse return found.values();
            const entry = try found.getOrPut(arena, key);
            if (entry.found_existing) continue;
            const tree = try resolver.cache.fetch(visit.request.url, commit);
            const directory = try std.fs.path.resolve(arena, &.{ tree.path, visit.request.folder });
            const library = try resolver.reader.read(resolver.reader.context, visit.request.name, directory) orelse return error.Reported;
            entry.value_ptr.* = .{
                .name = visit.request.name,
                .url = visit.request.url,
                .commit = commit,
                .folder = visit.request.folder,
                .sha256 = tree.sha256,
                .sources = library.sources,
                .needs = library.needs,
                .onlyForTests = visit.for_tests,
            };
            for (library.needs) |need| {
                if (isRelative(need.url)) return resolver.fail("{s} needs {s} from {s}, which is a path on somebody's own machine", .{ visit.request.name, need.name, need.url });
                try queue.append(arena, .{ .request = need, .wanted_by = visit.request.name, .for_tests = visit.for_tests });
            }
        }
        return found.values();
    }

    fn choose(resolver: *Resolver, key: []const u8, visit: Visit) !?[]const u8 {
        const entry = try resolver.chosen.getOrPut(resolver.arena, key);
        if (!entry.found_existing) {
            const commit = (try resolver.cache.fetch(visit.request.url, visit.request.commit)).commit;
            entry.value_ptr.* = .{ .commit = commit, .pinned = false, .wanted_by = visit.wanted_by };
            return commit;
        }
        const choice = entry.value_ptr;
        if (choice.pinned or std.mem.startsWith(u8, choice.commit, visit.request.commit)) return choice.commit;
        const other = (try resolver.cache.fetch(visit.request.url, visit.request.commit)).commit;
        const winner = try resolver.cache.newest(visit.request.url, choice.commit, other) orelse return resolver.fail(
            "{s} wants {s} at {s} and {s} wants it at {s}, and neither one comes after the other; pick one by adding it to your own build.java",
            .{ choice.wanted_by, key, git.short(choice.commit), visit.wanted_by, git.short(other) },
        );
        if (std.mem.eql(u8, winner, choice.commit)) return choice.commit;
        choice.* = .{ .commit = winner, .pinned = false, .wanted_by = visit.wanted_by };
        resolver.changed = true;
        return null;
    }
};

fn isRelative(url: []const u8) bool {
    return std.mem.startsWith(u8, url, ".");
}

fn keyOf(cache: *const git.Cache, request: Request) Allocator.Error![]const u8 {
    const identity = try cache.identity(request.url);
    return if (request.folder.len == 0) identity else std.fmt.allocPrint(cache.arena, "{s}#{s}", .{ identity, request.folder });
}

pub fn sameRequests(a: []const Request, b: []const Request) bool {
    if (a.len != b.len) return false;
    for (a, b) |left, right| {
        if (left.forTests != right.forTests) return false;
        inline for (.{ "name", "url", "commit", "folder" }) |field| if (!std.mem.eql(u8, @field(left, field), @field(right, field))) return false;
    }
    return true;
}

pub fn writeTree(w: *std.Io.Writer, cache: *const git.Cache, lock: Lock) !void {
    for (lock.requested) |request| try writeBranch(w, cache, lock, request, 0);
}

fn writeBranch(w: *std.Io.Writer, cache: *const git.Cache, lock: Lock, request: Request, depth: usize) !void {
    const key = try keyOf(cache, request);
    for (lock.resolved) |entry| {
        if (!std.mem.eql(u8, try keyOf(cache, .{ .name = "", .url = entry.url, .commit = "", .folder = entry.folder }), key)) continue;
        try w.splatByteAll(' ', depth * 2);
        try w.print("{s} {s}  {s}", .{ request.name, git.short(entry.commit), key });
        if (request.forTests and depth == 0) try w.writeAll("  (tests only)");
        if (!std.mem.startsWith(u8, entry.commit, request.commit)) try w.print("  (asked for {s})", .{git.short(request.commit)});
        try w.writeByte('\n');
        if (depth < 20) for (entry.needs) |need| try writeBranch(w, cache, lock, need, depth + 1);
        return;
    }
}
