const std = @import("std");
const git = @import("git.zig");
const maven = @import("maven.zig");
const unpack = @import("unpack.zig");

const Allocator = std.mem.Allocator;

pub const Kind = enum { git, maven };

pub const Request = struct {
    kind: Kind = .git,
    name: []const u8,
    from: []const u8 = "",
    version: []const u8,
    folder: []const u8 = "",
    forTests: bool = false,
    excludes: []const []const u8 = &.{},
};

pub const Resolved = struct {
    kind: Kind,
    name: []const u8,
    from: []const u8,
    version: []const u8,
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

pub const Store = struct {
    git: git.Cache,
    maven: maven.Repository,
    failure: []const u8 = "",

    fn pin(store: *Store, request: Request) ![]const u8 {
        return switch (request.kind) {
            .git => (try store.git.fetch(request.from, request.version)).commit,
            .maven => store.maven.pin(request),
        };
    }

    fn newest(store: *Store, request: Request, a: []const u8, b: []const u8) !?[]const u8 {
        return switch (request.kind) {
            .git => store.git.newest(request.from, a, b),
            .maven => if (maven.order(a, b) == .lt) b else a,
        };
    }

    fn keyOf(store: *const Store, kind: Kind, name: []const u8, from: []const u8, folder: []const u8) Allocator.Error![]const u8 {
        if (kind == .maven) return name;
        const identity = try store.git.identity(from);
        return if (folder.len == 0) identity else std.fmt.allocPrint(store.git.arena, "{s}#{s}", .{ identity, folder });
    }

    fn keyFor(store: *const Store, request: Request) Allocator.Error![]const u8 {
        return store.keyOf(request.kind, request.name, request.from, request.folder);
    }

    pub fn path(store: *Store, entry: Resolved) ![]const u8 {
        return switch (entry.kind) {
            .git => store.git.treePath(entry.from, entry.version),
            .maven => store.maven.sourcePath(entry.name, entry.version),
        };
    }

    pub fn hash(store: *Store, entry: Resolved) ![]const u8 {
        const place = try store.path(entry);
        return switch (entry.kind) {
            .git => if (unpack.exists(store.git.io, place)) store.git.savedHash(place) else (try store.git.fetch(entry.from, entry.version)).sha256,
            .maven => if (unpack.exists(store.maven.io, place)) store.maven.savedHash(place) else (try store.maven.download(entry.name, entry.version, entry.from)) orelse "",
        };
    }

    pub fn problem(store: *const Store) []const u8 {
        for ([_][]const u8{ store.failure, store.git.problem, store.maven.problem }) |text| if (text.len > 0) return text;
        return "";
    }

    pub fn fail(store: *Store, comptime format: []const u8, args: anytype) error{ DependencyFailed, OutOfMemory } {
        store.failure = try std.fmt.allocPrint(store.git.arena, format, args);
        return error.DependencyFailed;
    }
};

pub const Resolver = struct {
    arena: Allocator,
    store: *Store,
    reader: Reader,
    chosen: std.StringArrayHashMapUnmanaged(Choice) = .empty,
    changed: bool = false,

    const Choice = struct {
        version: []const u8,
        pinned: bool,
        wanted_by: []const u8,
    };

    const Visit = struct {
        request: Request,
        wanted_by: []const u8,
        for_tests: bool,
    };

    pub fn resolve(resolver: *Resolver, root: []const u8, requested: []const Request) ![]const Resolved {
        const store = resolver.store;
        for (requested) |request| {
            const key = try store.keyFor(request);
            const version = try store.pin(request);
            const entry = try resolver.chosen.getOrPut(resolver.arena, key);
            if (entry.found_existing and !std.mem.eql(u8, entry.value_ptr.version, version)) {
                return store.fail("build.java asks for {s} twice, at {s} and {s}", .{ key, shown(request.kind, entry.value_ptr.version), shown(request.kind, version) });
            }
            entry.value_ptr.* = .{ .version = version, .pinned = true, .wanted_by = root };
        }
        while (true) {
            resolver.changed = false;
            const found = try resolver.walk(root, requested);
            if (!resolver.changed) return resolver.completed(requested, found);
        }
    }

    fn walk(resolver: *Resolver, root: []const u8, requested: []const Request) ![]Resolved {
        const arena = resolver.arena;
        const store = resolver.store;
        var found: std.StringArrayHashMapUnmanaged(Resolved) = .empty;
        var queue: std.ArrayList(Visit) = .empty;
        for ([_]bool{ false, true }) |for_tests| {
            for (requested) |request| if (request.forTests == for_tests) try queue.append(arena, .{ .request = request, .wanted_by = root, .for_tests = for_tests });
        }
        var next: usize = 0;
        while (next < queue.items.len) : (next += 1) {
            const visit = queue.items[next];
            const request = visit.request;
            const key = try store.keyFor(request);
            const version = try resolver.choose(key, visit) orelse return found.values();
            const entry = try found.getOrPut(arena, key);
            if (entry.found_existing) continue;
            entry.value_ptr.* = .{
                .kind = request.kind,
                .name = request.name,
                .from = request.from,
                .version = version,
                .folder = request.folder,
                .sha256 = "",
                .sources = &.{},
                .needs = &.{},
                .onlyForTests = visit.for_tests,
            };
            const resolved = entry.value_ptr;
            switch (request.kind) {
                .git => {
                    const tree = try store.git.fetch(request.from, version);
                    const directory = try std.fs.path.resolve(arena, &.{ tree.path, request.folder });
                    const library = try resolver.reader.read(resolver.reader.context, request.name, directory) orelse return error.Reported;
                    resolved.sha256 = tree.sha256;
                    resolved.sources = library.sources;
                    resolved.needs = library.needs;
                },
                .maven => resolved.needs = try store.maven.needs(request.name, version, request.from, request.excludes),
            }
            for (resolved.needs) |need| {
                if (std.mem.startsWith(u8, need.from, ".")) return store.fail("{s} needs {s} from {s}, which is a path on somebody's own machine", .{ request.name, need.name, need.from });
                try queue.append(arena, .{ .request = need, .wanted_by = request.name, .for_tests = visit.for_tests });
            }
        }
        return found.values();
    }

    fn choose(resolver: *Resolver, key: []const u8, visit: Visit) !?[]const u8 {
        const store = resolver.store;
        const request = visit.request;
        const entry = try resolver.chosen.getOrPut(resolver.arena, key);
        if (!entry.found_existing) {
            const version = try store.pin(request);
            entry.value_ptr.* = .{ .version = version, .pinned = false, .wanted_by = visit.wanted_by };
            return version;
        }
        const choice = entry.value_ptr;
        if (choice.pinned or matches(request, choice.version)) return choice.version;
        const other = try store.pin(request);
        const winner = try store.newest(request, choice.version, other) orelse return store.fail(
            "{s} wants {s} at {s} and {s} wants it at {s}, and neither one comes after the other; pick one by adding it to your own build.java",
            .{ choice.wanted_by, key, shown(request.kind, choice.version), visit.wanted_by, shown(request.kind, other) },
        );
        if (std.mem.eql(u8, winner, choice.version)) return choice.version;
        choice.* = .{ .version = winner, .pinned = false, .wanted_by = visit.wanted_by };
        resolver.changed = true;
        return null;
    }

    fn completed(resolver: *Resolver, requested: []const Request, found: []Resolved) ![]const Resolved {
        const store = resolver.store;
        for (found) |*entry| {
            if (entry.kind != .maven) continue;
            if (try store.maven.download(entry.name, entry.version, entry.from)) |sha256| {
                entry.sha256 = sha256;
                entry.sources = &.{"."};
                continue;
            }
            if (entry.needs.len > 0) continue;
            for (requested) |request| if (request.kind == .maven and std.mem.eql(u8, request.name, entry.name)) {
                return store.fail("{s} {s} doesn't publish its sources, and javai runs source code", .{ entry.name, entry.version });
            };
        }
        return found;
    }
};

fn matches(request: Request, version: []const u8) bool {
    return if (request.kind == .git) std.mem.startsWith(u8, version, request.version) else std.mem.eql(u8, version, request.version);
}

fn shown(kind: Kind, version: []const u8) []const u8 {
    return if (kind == .git) git.short(version) else version;
}

pub fn sameRequests(a: []const Request, b: []const Request) bool {
    if (a.len != b.len) return false;
    for (a, b) |left, right| {
        if (left.kind != right.kind or left.forTests != right.forTests or left.excludes.len != right.excludes.len) return false;
        inline for (.{ "name", "from", "version", "folder" }) |field| if (!std.mem.eql(u8, @field(left, field), @field(right, field))) return false;
        for (left.excludes, right.excludes) |x, y| if (!std.mem.eql(u8, x, y)) return false;
    }
    return true;
}

pub const Tree = struct {
    arena: Allocator,
    w: *std.Io.Writer,
    store: *const Store,
    lock: Lock,
    expanded: std.StringHashMapUnmanaged(void) = .empty,

    pub fn write(tree: *Tree) !void {
        for (tree.lock.requested) |request| try tree.branch(request, 0);
    }

    fn branch(tree: *Tree, request: Request, depth: usize) !void {
        const key = try tree.store.keyFor(request);
        const w = tree.w;
        for (tree.lock.resolved) |entry| {
            if (!std.mem.eql(u8, try tree.store.keyOf(entry.kind, entry.name, entry.from, entry.folder), key)) continue;
            try w.splatByteAll(' ', depth * 2);
            if (entry.kind == .git) try w.print("{s} {s}  {s}", .{ request.name, git.short(entry.version), key }) else try w.print("{s} {s}", .{ key, entry.version });
            if (request.forTests and depth == 0) try w.writeAll("  (tests only)");
            if (!matches(request, entry.version)) try w.print("  (asked for {s})", .{shown(entry.kind, request.version)});
            if (entry.sources.len == 0) try w.writeAll("  (no sources)");
            try w.writeByte('\n');
            if ((try tree.expanded.getOrPut(tree.arena, key)).found_existing) return;
            for (entry.needs) |need| try tree.branch(need, depth + 1);
            return;
        }
    }
};
