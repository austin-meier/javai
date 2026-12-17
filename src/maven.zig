const std = @import("std");
const dependencies = @import("dependencies.zig");
const git = @import("git.zig");
const xml = @import("xml.zig");
const zip = @import("zip.zig");

const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;
const Request = dependencies.Request;

pub const Error = error{ MavenFailed, OutOfMemory };

const central = "https://repo1.maven.org/maven2";
const max_parents = 20;

const Declared = struct {
    group: []const u8,
    artifact: []const u8,
    version: []const u8,
    scope: []const u8,
    type: []const u8,
    classifier: []const u8,
    optional: bool,
    excludes: []const []const u8,

    fn same(a: Declared, b: Declared) bool {
        return std.mem.eql(u8, a.group, b.group) and std.mem.eql(u8, a.artifact, b.artifact) and std.mem.eql(u8, a.type, b.type) and std.mem.eql(u8, a.classifier, b.classifier);
    }
};

const Pom = struct {
    packaging: []const u8,
    relocated: ?Request,
    managed: []const Declared,
    declared: []const Declared,
};

pub const Repository = struct {
    arena: Allocator,
    io: std.Io,
    home: []const u8,
    environ: ?*const std.process.Environ.Map,
    out: *std.Io.Writer,
    problem: []const u8 = "",
    client: ?std.http.Client = null,
    poms: std.StringHashMapUnmanaged(Pom) = .empty,

    pub fn close(repository: *Repository) void {
        if (repository.client) |*client| client.deinit();
        repository.client = null;
    }

    fn fail(repository: *Repository, comptime format: []const u8, args: anytype) Error {
        repository.problem = try std.fmt.allocPrint(repository.arena, format, args);
        return error.MavenFailed;
    }

    fn folder(repository: *Repository, name: []const u8, version: []const u8) Error![]const u8 {
        const group, const artifact = try repository.split(name);
        if (!isSafe(version)) return repository.fail("{s} isn't a version of {s}", .{ version, name });
        const path = try repository.arena.dupe(u8, group);
        std.mem.replaceScalar(u8, path, '.', '/');
        return std.fmt.allocPrint(repository.arena, "{s}/{s}/{s}", .{ path, artifact, version });
    }

    fn split(repository: *Repository, name: []const u8) Error!struct { []const u8, []const u8 } {
        const colon = std.mem.indexOfScalar(u8, name, ':') orelse return repository.fail("{s} should look like group:name", .{name});
        const group = name[0..colon];
        const artifact = name[colon + 1 ..];
        if (!isSafe(group) or !isSafe(artifact)) return repository.fail("{s} isn't a Maven name", .{name});
        return .{ group, artifact };
    }

    pub fn sourcePath(repository: *Repository, name: []const u8, version: []const u8) Error![]const u8 {
        return std.fs.path.join(repository.arena, &.{ repository.home, "maven", try repository.folder(name, version), "sources" });
    }

    fn fileNamed(repository: *Repository, name: []const u8, version: []const u8, ending: []const u8) Error![]const u8 {
        const artifact = (try repository.split(name))[1];
        return std.fmt.allocPrint(repository.arena, "{s}/{s}-{s}{s}", .{ try repository.folder(name, version), artifact, version, ending });
    }

    pub fn pin(repository: *Repository, request: Request) Error![]const u8 {
        const version = fixedVersion(request.version);
        _ = try repository.pom(request.name, version, request.from);
        return version;
    }

    pub fn needs(repository: *Repository, name: []const u8, version: []const u8, from: []const u8, excluded: []const []const u8) Error![]const Request {
        const arena = repository.arena;
        const model = try repository.pom(name, version, from);
        if (model.relocated) |target| return arena.dupe(Request, &.{target});
        var found: std.ArrayList(Request) = .empty;
        for (model.declared) |declared| {
            const managed = for (model.managed) |candidate| {
                if (candidate.same(declared)) break candidate;
            } else null;
            const scope = if (declared.scope.len > 0) declared.scope else if (managed) |rule| rule.scope else "";
            if (declared.optional or !isRuntime(scope) or declared.classifier.len > 0 or !std.mem.eql(u8, declared.type, "jar")) continue;
            const full = try std.fmt.allocPrint(arena, "{s}:{s}", .{ declared.group, declared.artifact });
            if (excludes(excluded, full)) continue;
            const wanted = if (declared.version.len > 0) declared.version else if (managed) |rule| rule.version else "";
            if (wanted.len == 0) return repository.fail("{s} {s} needs {s} without saying which version", .{ name, version, full });
            try found.append(arena, .{
                .kind = .maven,
                .name = full,
                .from = from,
                .version = fixedVersion(wanted),
                .excludes = try std.mem.concat(arena, []const u8, &.{ excluded, declared.excludes, if (managed) |rule| rule.excludes else &.{} }),
            });
        }
        return found.items;
    }

    fn pom(repository: *Repository, name: []const u8, version: []const u8, from: []const u8) Error!Pom {
        const path = try repository.fileNamed(name, version, ".pom");
        if (repository.poms.get(path)) |known| return known;
        const made = try repository.readPom(name, version, from, 0);
        try repository.poms.put(repository.arena, path, made);
        return made;
    }

    fn readPom(repository: *Repository, name: []const u8, version: []const u8, from: []const u8, imports: usize) Error!Pom {
        const arena = repository.arena;
        var chain: std.ArrayList(xml.Node) = .empty;
        var next_name = name;
        var next_version = version;
        while (chain.items.len < max_parents) {
            const root = try repository.pomText(next_name, next_version, from);
            try chain.append(arena, root);
            const parent = root.child("parent") orelse break;
            next_name = try std.fmt.allocPrint(arena, "{s}:{s}", .{ parent.textAt("groupId") orelse "", parent.textAt("artifactId") orelse "" });
            next_version = parent.textAt("version") orelse "";
        }
        var model: Model = .{ .arena = arena, .chain = chain.items, .name = name, .version = version };
        var managed: std.ArrayList(Declared) = .empty;
        var declared: std.ArrayList(Declared) = .empty;
        for (chain.items) |root| {
            for ((root.child("dependencyManagement") orelse xml.Node{ .name = "" }).childrenAt("dependencies")) |node| try managed.append(arena, try model.read(node));
            for (root.childrenAt("dependencies")) |node| {
                const entry = try model.read(node);
                for (declared.items) |existing| {
                    if (existing.same(entry)) break;
                } else try declared.append(arena, entry);
            }
        }
        for (0..managed.items.len) |index| {
            const entry = managed.items[index];
            if (!std.mem.eql(u8, entry.scope, "import") or imports >= max_parents) continue;
            const imported = try repository.readPom(try std.fmt.allocPrint(arena, "{s}:{s}", .{ entry.group, entry.artifact }), entry.version, from, imports + 1);
            try managed.appendSlice(arena, imported.managed);
        }
        const self = chain.items[0];
        return .{
            .packaging = self.textAt("packaging") orelse "jar",
            .relocated = try model.relocation(self, from),
            .managed = managed.items,
            .declared = declared.items,
        };
    }

    fn pomText(repository: *Repository, name: []const u8, version: []const u8, from: []const u8) Error!xml.Node {
        const text = try repository.file(try repository.fileNamed(name, version, ".pom"), from, .kept) orelse
            return repository.fail("there's no {s} {s} in {s}", .{ name, version, if (from.len > 0) from else "Maven Central" });
        return xml.parse(repository.arena, text) catch |err| switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.InvalidXml => repository.fail("the POM of {s} {s} isn't valid XML", .{ name, version }),
        };
    }

    pub fn download(repository: *Repository, name: []const u8, version: []const u8, from: []const u8) Error!?[]const u8 {
        const path = try repository.sourcePath(name, version);
        if (repository.exists(path)) return try repository.savedHash(path);
        if (std.mem.eql(u8, (try repository.pom(name, version, from)).packaging, "pom")) return null;
        repository.out.print("fetching {s} {s}\n", .{ name, version }) catch return error.MavenFailed;
        repository.out.flush() catch return error.MavenFailed;
        const jar = try repository.file(try repository.fileNamed(name, version, "-sources.jar"), from, .temporary) orelse return null;
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(jar, &digest, .{});
        const sha256 = try repository.arena.dupe(u8, &std.fmt.bytesToHex(digest, .lower));
        repository.unpack(jar, path) catch |err| return repository.fail("can't unpack the sources of {s} {s}: {s}", .{ name, version, @errorName(err) });
        Dir.cwd().writeFile(repository.io, .{ .sub_path = try hashPath(repository.arena, path), .data = sha256 }) catch |err| return repository.fail("can't write {s}: {s}", .{ path, @errorName(err) });
        return sha256;
    }

    pub fn exists(repository: *const Repository, path: []const u8) bool {
        Dir.cwd().access(repository.io, path, .{}) catch return false;
        return true;
    }

    pub fn savedHash(repository: *Repository, path: []const u8) Error![]const u8 {
        return Dir.cwd().readFileAlloc(repository.io, try hashPath(repository.arena, path), repository.arena, .unlimited) catch
            repository.fail("{s} is incomplete; delete it and try again", .{path});
    }

    fn unpack(repository: *Repository, jar: []const u8, path: []const u8) !void {
        const arena = repository.arena;
        const io = repository.io;
        const partial = try std.fmt.allocPrint(arena, "{s}.partial", .{path});
        Dir.cwd().deleteTree(io, partial) catch {};
        try Dir.cwd().createDirPath(io, partial);
        var target = try Dir.cwd().openDir(io, partial, .{});
        defer target.close(io);
        var entries = try zip.Iterator.init(jar);
        while (try entries.next()) |entry| {
            const name = entry.name;
            if (name.len == 0 or name[name.len - 1] == '/' or std.mem.startsWith(u8, name, "META-INF/")) continue;
            if (!git.staysInside(name)) return error.UnsafePath;
            if (std.fs.path.dirname(name)) |inner| try target.createDirPath(io, inner);
            try target.writeFile(io, .{ .sub_path = name, .data = try entry.read(arena) });
        }
        Dir.cwd().rename(partial, Dir.cwd(), path, io) catch |err| if (!repository.exists(path)) return err;
    }

    fn file(repository: *Repository, name: []const u8, from: []const u8, keep: enum { kept, temporary }) Error!?[]const u8 {
        const arena = repository.arena;
        const cached = try std.fs.path.join(arena, &.{ repository.home, "maven", name });
        if (keep == .kept) if (Dir.cwd().readFileAlloc(repository.io, cached, arena, .unlimited)) |text| return text else |_| {};
        const content = (if (from.len > 0) try repository.get(from, name) else null) orelse try repository.get(central, name) orelse return null;
        if (keep == .kept) {
            Dir.cwd().createDirPath(repository.io, std.fs.path.dirname(cached).?) catch |err| return repository.fail("can't create {s}: {s}", .{ cached, @errorName(err) });
            Dir.cwd().writeFile(repository.io, .{ .sub_path = cached, .data = content }) catch |err| return repository.fail("can't write {s}: {s}", .{ cached, @errorName(err) });
        }
        return content;
    }

    fn get(repository: *Repository, base: []const u8, name: []const u8) Error!?[]const u8 {
        const arena = repository.arena;
        const url = try std.fmt.allocPrint(arena, "{s}/{s}", .{ std.mem.trimEnd(u8, base, "/"), name });
        if (std.mem.startsWith(u8, url, "file://")) {
            return Dir.cwd().readFileAlloc(repository.io, url["file://".len..], arena, .unlimited) catch |err| switch (err) {
                error.OutOfMemory => error.OutOfMemory,
                else => null,
            };
        }
        if (!std.mem.startsWith(u8, url, "https://")) return repository.fail("{s} has to start with https://", .{base});
        if (repository.client == null) {
            repository.client = .{ .allocator = std.heap.smp_allocator, .io = repository.io };
            if (repository.environ) |environ| repository.client.?.initDefaultProxies(arena, environ) catch return repository.fail("the proxy settings aren't usable", .{});
        }
        var body: std.Io.Writer.Allocating = .init(arena);
        const result = repository.client.?.fetch(.{ .location = .{ .url = url }, .response_writer = &body.writer }) catch |err| return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => repository.fail("can't download {s}: {s}", .{ url, @errorName(err) }),
        };
        if (result.status == .not_found) return null;
        if (result.status != .ok) return repository.fail("can't download {s}: the server said {d}", .{ url, @as(u32, @backingInt(result.status)) });
        return body.written();
    }
};

const Model = struct {
    arena: Allocator,
    chain: []const xml.Node,
    name: []const u8,
    version: []const u8,

    fn read(model: *Model, node: xml.Node) Error!Declared {
        var excluded: std.ArrayList([]const u8) = .empty;
        for (node.childrenAt("exclusions")) |exclusion| {
            try excluded.append(model.arena, try std.fmt.allocPrint(model.arena, "{s}:{s}", .{ try model.text(exclusion, "groupId", "*"), try model.text(exclusion, "artifactId", "*") }));
        }
        return .{
            .group = try model.text(node, "groupId", ""),
            .artifact = try model.text(node, "artifactId", ""),
            .version = try model.text(node, "version", ""),
            .scope = try model.text(node, "scope", ""),
            .type = try model.text(node, "type", "jar"),
            .classifier = try model.text(node, "classifier", ""),
            .optional = std.mem.eql(u8, try model.text(node, "optional", "false"), "true"),
            .excludes = excluded.items,
        };
    }

    fn relocation(model: *Model, root: xml.Node, from: []const u8) Error!?Request {
        const target = (root.child("distributionManagement") orelse return null).child("relocation") orelse return null;
        const colon = std.mem.indexOfScalar(u8, model.name, ':').?;
        const group = try model.text(target, "groupId", model.name[0..colon]);
        const artifact = try model.text(target, "artifactId", model.name[colon + 1 ..]);
        return .{ .kind = .maven, .name = try std.fmt.allocPrint(model.arena, "{s}:{s}", .{ group, artifact }), .from = from, .version = try model.text(target, "version", model.version) };
    }

    fn text(model: *Model, node: xml.Node, name: []const u8, default: []const u8) Error![]const u8 {
        return model.filled(node.textAt(name) orelse return default, 0);
    }

    fn filled(model: *Model, value: []const u8, depth: usize) Error![]const u8 {
        const start = std.mem.indexOf(u8, value, "${") orelse return value;
        const end = std.mem.indexOfScalarPos(u8, value, start, '}') orelse return value;
        if (depth > 20) return value;
        const known = model.property(value[start + 2 .. end]) orelse return value;
        const replaced = try std.mem.concat(model.arena, u8, &.{ value[0..start], known, value[end + 1 ..] });
        return model.filled(replaced, depth + 1);
    }

    fn property(model: *const Model, name: []const u8) ?[]const u8 {
        const own = if (std.mem.startsWith(u8, name, "project.")) name["project.".len..] else if (std.mem.startsWith(u8, name, "pom.")) name["pom.".len..] else name;
        const colon = std.mem.indexOfScalar(u8, model.name, ':').?;
        if (std.mem.eql(u8, own, "version")) return model.version;
        if (std.mem.eql(u8, own, "groupId")) return model.name[0..colon];
        if (std.mem.eql(u8, own, "artifactId")) return model.name[colon + 1 ..];
        if (std.mem.startsWith(u8, own, "parent.")) if (model.chain[0].child("parent")) |parent| return parent.textAt(own["parent.".len..]);
        for (model.chain) |root| if (root.child("properties")) |properties| if (properties.textAt(name)) |found| return found;
        return null;
    }
};

fn hashPath(arena: Allocator, path: []const u8) Allocator.Error![]const u8 {
    return std.fmt.allocPrint(arena, "{s}.sha256", .{path});
}

fn isRuntime(scope: []const u8) bool {
    return scope.len == 0 or std.mem.eql(u8, scope, "compile") or std.mem.eql(u8, scope, "runtime");
}

fn isSafe(text: []const u8) bool {
    if (text.len == 0 or text[0] == '.') return false;
    for (text) |byte| if (!std.ascii.isAlphanumeric(byte) and std.mem.indexOfScalar(u8, "._-+", byte) == null) return false;
    return std.mem.indexOf(u8, text, "..") == null;
}

fn excludes(list: []const []const u8, name: []const u8) bool {
    const colon = std.mem.indexOfScalar(u8, name, ':').?;
    for (list) |pattern| {
        const split = std.mem.indexOfScalar(u8, pattern, ':') orelse continue;
        const group = pattern[0..split];
        const artifact = pattern[split + 1 ..];
        if (!std.mem.eql(u8, group, "*") and !std.mem.eql(u8, group, name[0..colon])) continue;
        if (std.mem.eql(u8, artifact, "*") or std.mem.eql(u8, artifact, name[colon + 1 ..])) return true;
    }
    return false;
}

fn fixedVersion(version: []const u8) []const u8 {
    if (version.len < 2 or (version[0] != '[' and version[0] != '(')) return version;
    const end = std.mem.indexOfAny(u8, version, "])") orelse return version;
    const range = version[1..end];
    const comma = std.mem.indexOfScalar(u8, range, ',') orelse return std.mem.trim(u8, range, " ");
    const low = std.mem.trim(u8, range[0..comma], " ");
    return if (low.len > 0) low else std.mem.trim(u8, range[comma + 1 ..], " ");
}

const Token = struct {
    text: []const u8,
    dashed: bool,

    fn isNumber(token: Token) bool {
        return token.text.len > 0 and std.ascii.isDigit(token.text[0]);
    }
};

const Tokens = struct {
    text: []const u8,
    at: usize = 0,

    fn next(tokens: *Tokens) ?Token {
        if (tokens.at >= tokens.text.len) return null;
        const dashed = tokens.at > 0 and tokens.text[tokens.at] != '.';
        if (tokens.at > 0 and (tokens.text[tokens.at] == '.' or tokens.text[tokens.at] == '-')) tokens.at += 1;
        const start = tokens.at;
        while (tokens.at < tokens.text.len) : (tokens.at += 1) {
            const byte = tokens.text[tokens.at];
            if (byte == '.' or byte == '-') break;
            if (tokens.at > start and std.ascii.isDigit(byte) != std.ascii.isDigit(tokens.text[start])) break;
        }
        const text = tokens.text[start..tokens.at];
        return .{ .text = if (text.len == 0) "0" else text, .dashed = dashed };
    }
};

fn rankOf(text: []const u8) u8 {
    const ranks = [_]struct { []const u8, u8 }{
        .{ "alpha", 1 }, .{ "a", 1 },        .{ "beta", 2 }, .{ "b", 2 },     .{ "milestone", 3 }, .{ "m", 3 },       .{ "rc", 4 },
        .{ "cr", 4 },    .{ "snapshot", 5 }, .{ "", 6 },     .{ "final", 6 }, .{ "ga", 6 },        .{ "release", 6 }, .{ "sp", 7 },
    };
    for (ranks) |rank| if (std.ascii.eqlIgnoreCase(rank[0], text)) return rank[1];
    return 8;
}

fn orderTokens(a: ?Token, b: ?Token) std.math.Order {
    if (a == null and b == null) return .eq;
    if (a == null) return orderTokens(b, null).invert();
    const left = a.?;
    if (left.isNumber()) {
        const digits = std.mem.trimStart(u8, left.text, "0");
        if (b == null) return if (digits.len == 0) .eq else .gt;
        if (!b.?.isNumber()) return .gt;
        if (left.dashed != b.?.dashed) return if (left.dashed) .lt else .gt;
        const others = std.mem.trimStart(u8, b.?.text, "0");
        return if (digits.len != others.len) std.math.order(digits.len, others.len) else std.mem.order(u8, digits, others);
    }
    if (b != null and b.?.isNumber()) return .lt;
    const right = if (b) |token| token.text else "";
    const ranks = std.math.order(rankOf(left.text), rankOf(right));
    return if (ranks != .eq or rankOf(left.text) < 8) ranks else std.ascii.orderIgnoreCase(left.text, right);
}

pub fn order(a: []const u8, b: []const u8) std.math.Order {
    var left: Tokens = .{ .text = a };
    var right: Tokens = .{ .text = b };
    while (true) {
        const x = left.next();
        const y = right.next();
        if (x == null and y == null) return .eq;
        const result = orderTokens(x, y);
        if (result != .eq) return result;
    }
}

test "versions sort like Maven sorts them" {
    const sorted = [_][]const u8{ "0.9", "1.0-alpha-1", "1.0-alpha-2", "1.0-beta", "1.0-m1", "1.0-rc1", "1.0-SNAPSHOT", "1.0", "1.0-sp", "1.0-android", "1.0-jre", "1.0-1", "1.0.1", "1.2", "1.10", "2.0.0.RELEASE", "2.0.1", "33.0.0-jre", "9999.0-empty" };
    for (sorted[0 .. sorted.len - 1], sorted[1..]) |low, high| {
        errdefer std.debug.print("{s} should be before {s}\n", .{ low, high });
        try std.testing.expectEqual(.lt, order(low, high));
        try std.testing.expectEqual(.gt, order(high, low));
    }
    for ([_][2][]const u8{ .{ "1", "1.0.0" }, .{ "1.0", "1.0.Final" }, .{ "1.0-rc", "1.0-CR" }, .{ "1.0-ga", "1" }, .{ "1.01", "1.1" } }) |pair| try std.testing.expectEqual(.eq, order(pair[0], pair[1]));
}

test "ranges pick their lowest version" {
    try std.testing.expectEqualStrings("1.2", fixedVersion("[1.2]"));
    try std.testing.expectEqualStrings("1.0", fixedVersion("[1.0,2.0)"));
    try std.testing.expectEqualStrings("3", fixedVersion("(,3]"));
    try std.testing.expectEqualStrings("1.5", fixedVersion("1.5"));
}

test "names can't leave the cache" {
    try std.testing.expect(isSafe("org.apache.commons") and isSafe("1.0-beta_2+b"));
    try std.testing.expect(!isSafe("..") and !isSafe("a/b") and !isSafe("a..b") and !isSafe("") and !isSafe("${x}"));
    try std.testing.expect(excludes(&.{"*:*"}, "a:b") and excludes(&.{"a:*"}, "a:b") and !excludes(&.{"a:c"}, "a:b"));
}
