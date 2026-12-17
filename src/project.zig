const std = @import("std");
const ast = @import("syntax/ast.zig");
const dependencies = @import("dependencies.zig");
const git = @import("git.zig");
const run = @import("run.zig");
const sources = @import("sources.zig");
const syntax = @import("syntax.zig");
const tests = @import("tests.zig");
const vm_module = @import("vm/vm.zig");

const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;

const Description = struct {
    name: []const u8,
    version: []const u8,
    main: ?[]const u8,
    sources: []const []const u8,
    tests: []const []const u8,
    comptimeInputs: []const []const u8,
    requests: []const dependencies.Request,
};

pub const Setup = struct {
    gpa: Allocator,
    arena: Allocator,
    io: std.Io,
    output: run.Output,
    home: ?[]const u8 = null,
    environ: ?*const std.process.Environ.Map = null,
};

pub const Project = struct {
    gpa: Allocator,
    arena: Allocator,
    io: std.Io,
    output: run.Output,
    setup: Setup,
    directory: []const u8,
    build: run.Parsed,
    description: Description,

    pub fn open(setup: Setup, start: []const u8) !?Project {
        const build_path = try findBuildFile(setup.arena, setup.io, start) orelse {
            try setup.output.err.writeAll("javai: there's no build.java here or in any folder above\n");
            return null;
        };
        return openAt(setup, build_path);
    }

    fn openAt(setup: Setup, build_path: []const u8) !?Project {
        const output = setup.output;
        const build = try run.readParsed(setup.arena, setup.io, build_path, output.err) orelse return null;
        const declares_project = for (build.unit.members) |member| {
            if (member == .method and isProjectMethod(member.method)) break true;
        } else false;
        if (!declares_project) {
            try output.err.print("{s}: error: there's no `Project project()` function here\n", .{build_path});
            return null;
        }
        var project: Project = .{
            .gpa = setup.gpa,
            .arena = setup.arena,
            .io = setup.io,
            .output = output,
            .setup = setup,
            .directory = std.fs.path.dirname(build_path) orelse ".",
            .build = build,
            .description = undefined,
        };
        project.description = try project.describe() orelse return null;
        return project;
    }

    fn describe(project: *Project) !?Description {
        const arena = project.arena;
        var captured: std.Io.Writer.Allocating = .init(arena);
        const call =
            \\void main() {
            \\    javai.build.Project project = project();
            \\    System.out.print("\0" + project.name() + "\0" + project.version() + "\0" + (project.main() == null ? "" : project.main())
            \\        + "\0" + String.join("\1", project.sources()) + "\0" + String.join("\1", project.tests()) + "\0" + String.join("\1", project.comptimeInputs()) + "\0");
            \\    for (javai.build.Dependency dependency : project.dependencies()) {
            \\        System.out.print(switch (dependency) {
            \\            case javai.build.Git(var url, var commit, var folder, var tests) -> "git\2\2" + url + "\2" + commit + "\2" + folder + "\2" + tests + "\2";
            \\            case javai.build.Maven(var name, var version, var repository, var excludes, var tests) ->
            \\                "maven\2" + name + "\2" + repository + "\2" + version + "\2\2" + tests + "\2" + String.join("\3", excludes);
            \\        } + "\1");
            \\    }
            \\}
        ;
        const code = try project.runBuildCode(call, &.{}, .{ .out = &captured.writer, .err = project.output.err }, null);
        const text = captured.written();
        if (code != 0) {
            try project.output.out.writeAll(text);
            return null;
        }
        var parts = std.mem.splitBackwardsScalar(u8, text, 0);
        const requests = parts.first();
        const inputs = parts.next().?;
        const test_folders = parts.next().?;
        const folders = parts.next().?;
        const main = parts.next().?;
        const version = parts.next().?;
        const name = parts.next().?;
        try project.output.out.writeAll(parts.rest());
        return .{
            .name = name,
            .version = version,
            .main = if (main.len > 0) main else null,
            .sources = try listed(arena, folders),
            .tests = try listed(arena, test_folders),
            .comptimeInputs = try listed(arena, inputs),
            .requests = try requestsIn(arena, requests),
        };
    }

    fn requestsIn(arena: Allocator, text: []const u8) ![]const dependencies.Request {
        const entries = try listed(arena, text);
        const requests = try arena.alloc(dependencies.Request, entries.len);
        for (entries, requests) |entry, *request| {
            var parts = std.mem.splitScalar(u8, entry, 2);
            const kind = std.meta.stringToEnum(dependencies.Kind, parts.next().?).?;
            const name = parts.next().?;
            const from = parts.next().?;
            const version = parts.next().?;
            const folder = parts.next().?;
            const for_tests = std.mem.eql(u8, parts.next().?, "true");
            request.* = .{
                .kind = kind,
                .name = if (kind == .git) git.nameOf(from, folder) else name,
                .from = from,
                .version = version,
                .folder = folder,
                .forTests = for_tests,
                .excludes = try pieces(arena, parts.next().?, 3),
            };
        }
        return requests;
    }

    fn lock(project: *const Project) !?dependencies.Lock {
        const arena = project.arena;
        const requested = project.description.requests;
        if (requested.len == 0) return .{ .requested = &.{}, .resolved = &.{} };
        const home = project.setup.home orelse {
            try project.output.err.writeAll("javai: set HOME or JAVAI_HOME, so dependencies have somewhere to go\n");
            return null;
        };
        var store = project.storeIn(home);
        defer store.maven.close();
        const path = try std.fs.path.join(arena, &.{ project.directory, "javai.lock" });
        if (try project.readLock(path)) |saved| if (dependencies.sameRequests(saved.requested, requested)) {
            project.restore(&store, saved) catch |err| return project.reportDependency(&store, err);
            return saved;
        };
        var resolver: dependencies.Resolver = .{ .arena = arena, .store = &store, .reader = .{ .context = @constCast(project), .read = readLibrary } };
        const resolved = resolver.resolve(project.description.name, requested) catch |err| return project.reportDependency(&store, err);
        const made: dependencies.Lock = .{ .requested = requested, .resolved = resolved };
        const text = try std.json.Stringify.valueAlloc(arena, made, .{ .whitespace = .indent_2 });
        try Dir.cwd().writeFile(project.io, .{ .sub_path = path, .data = try std.mem.concat(arena, u8, &.{ text, "\n" }) });
        return made;
    }

    fn storeIn(project: *const Project, home: []const u8) dependencies.Store {
        const setup = project.setup;
        return .{
            .git = .{ .arena = project.arena, .io = project.io, .home = home, .directory = project.directory, .environ = setup.environ, .out = project.output.err },
            .maven = .{ .arena = project.arena, .io = project.io, .home = home, .environ = setup.environ, .out = project.output.err },
        };
    }

    fn readLock(project: *const Project, path: []const u8) !?dependencies.Lock {
        const text = Dir.cwd().readFileAlloc(project.io, path, project.arena, .unlimited) catch return null;
        return std.json.parseFromSliceLeaky(dependencies.Lock, project.arena, text, .{}) catch {
            try project.output.err.print("javai: {s} isn't readable, so it's being made again\n", .{path});
            return null;
        };
    }

    fn restore(project: *const Project, store: *dependencies.Store, saved: dependencies.Lock) !void {
        _ = project;
        for (saved.resolved) |entry| {
            if (entry.sources.len == 0) continue;
            const sha256 = try store.hash(entry);
            if (std.mem.eql(u8, sha256, entry.sha256)) continue;
            return store.fail("{s} {s} isn't what javai.lock says it should be: expected sha256 {s}, got {s}", .{ entry.name, entry.version, entry.sha256, sha256 });
        }
    }

    fn reportDependency(project: *const Project, store: *const dependencies.Store, err: anyerror) !?dependencies.Lock {
        switch (err) {
            error.GitFailed, error.MavenFailed => try project.output.err.print("javai: {s}\n", .{store.problem()}),
            error.Reported => {},
            else => return err,
        }
        return null;
    }

    fn readLibrary(context: *anyopaque, name: []const u8, directory: []const u8) anyerror!?dependencies.Library {
        const project: *const Project = @ptrCast(@alignCast(context));
        const arena = project.arena;
        for ([_][]const u8{ "build.java", "build.javai" }) |file| {
            const path = try std.fs.path.join(arena, &.{ directory, file });
            Dir.cwd().access(project.io, path, .{}) catch continue;
            const library = try openAt(project.setup, path) orelse {
                try project.output.err.print("javai: can't read the build file of {s}\n", .{name});
                return null;
            };
            var needs: std.ArrayList(dependencies.Request) = .empty;
            for (library.description.requests) |request| if (!request.forTests) try needs.append(arena, request);
            return .{ .sources = library.description.sources, .needs = needs.items };
        }
        for ([_][]const u8{ "src/main/java", "src" }) |folder| {
            Dir.cwd().access(project.io, try std.fs.path.join(arena, &.{ directory, folder }), .{}) catch continue;
            return .{ .sources = try arena.dupe([]const u8, &.{folder}), .needs = &.{} };
        }
        return .{ .sources = &.{"."}, .needs = &.{} };
    }

    fn libraryFolders(project: *const Project, locked: dependencies.Lock, for_tests: bool) ![]const []const u8 {
        const arena = project.arena;
        var folders: std.ArrayList([]const u8) = .empty;
        var store = project.storeIn(project.setup.home orelse return &.{});
        for (locked.resolved) |entry| {
            if (entry.onlyForTests and !for_tests) continue;
            const tree = try store.path(entry);
            for (entry.sources) |source| try folders.append(arena, try std.fs.path.resolve(arena, &.{ tree, entry.folder, source }));
        }
        return folders.items;
    }

    pub fn showDependencies(project: *const Project) !u8 {
        const locked = try project.lock() orelse return 1;
        if (locked.resolved.len == 0) try project.output.out.print("{s} has no dependencies\n", .{project.description.name});
        const store = project.storeIn(project.setup.home orelse "");
        var tree: dependencies.Tree = .{ .arena = project.arena, .w = project.output.out, .store = &store, .lock = locked };
        try tree.write();
        return 0;
    }

    fn listed(arena: Allocator, text: []const u8) ![]const []const u8 {
        return pieces(arena, text, 1);
    }

    fn pieces(arena: Allocator, text: []const u8, separator: u8) ![]const []const u8 {
        var items: std.ArrayList([]const u8) = .empty;
        var parts = std.mem.splitScalar(u8, text, separator);
        while (parts.next()) |part| if (part.len > 0) try items.append(arena, part);
        return items.items;
    }

    fn runBuildCode(project: *Project, call: []const u8, arguments: []const []const u8, output: run.Output, host: ?vm_module.Host) !u8 {
        const arena = project.arena;
        const generated = try syntax.parse(arena, call);
        std.debug.assert(generated.diagnostics.len == 0);
        var build = project.build;
        build.unit.members = try std.mem.concat(arena, ast.Member, &.{ build.unit.members, generated.unit.members });
        var roots = try project.rootsFor(&.{"."});
        return run.runParsed(project.gpa, arena, project.io, build, .{ .roots = &roots, .arguments = arguments, .host = host }, output);
    }

    fn rootsFor(project: *const Project, folders: []const []const u8) !sources.Roots {
        const arena = project.arena;
        const directories = try arena.alloc([]const u8, folders.len);
        for (folders, directories) |folder, *directory| directory.* = try std.fs.path.resolve(arena, &.{ project.directory, folder });
        return .{ .arena = arena, .io = project.io, .directories = directories, .project = project.directory };
    }

    fn programRoots(project: *const Project, for_tests: bool) !?sources.Roots {
        const locked = try project.lock() orelse return null;
        const own = project.description.sources;
        var roots = try project.rootsFor(if (for_tests) try std.mem.concat(project.arena, []const u8, &.{ own, project.description.tests }) else own);
        roots.inputs = project.description.comptimeInputs;
        roots.dependencies = try project.libraryFolders(locked, for_tests);
        return roots;
    }

    pub fn runProgram(project: *const Project, arguments: []const []const u8) !u8 {
        var roots = try project.programRoots(false) orelse return 1;
        const path = try project.mainPath(&roots) orelse return 1;
        const main = try run.readParsed(project.arena, project.io, path, project.output.err) orelse return 1;
        return run.runParsed(project.gpa, project.arena, project.io, main, .{ .roots = &roots, .arguments = arguments }, project.output);
    }

    fn mainPath(project: *const Project, roots: *sources.Roots) !?[]const u8 {
        const err = project.output.err;
        if (project.description.main) |name| {
            const split = std.mem.lastIndexOfScalar(u8, name, '.');
            const package = try roots.package(if (split) |at| name[0..at] else "");
            for (package.files) |file| if (std.mem.eql(u8, file.name, if (split) |at| name[at + 1 ..] else name)) return file.path;
            try err.print("javai: build.java says main is in {s}, but there's no such file\n", .{name});
            return null;
        }
        const mains = try findMains(project.arena, roots);
        if (mains.len == 1) return mains[0].path;
        if (mains.len == 0) {
            try err.print("javai: there's no main method in {s}\n", .{try std.mem.join(project.arena, " or ", roots.directories)});
            return null;
        }
        try err.writeAll("javai: more than one class has a main method, so pick one in build.java:\n");
        for (mains) |main| try err.print("  .main(\"{s}\")\n", .{main.class});
        return null;
    }

    pub fn check(project: *const Project) !u8 {
        var roots = try project.programRoots(true) orelse return 1;
        return run.checkRoots(project.arena, project.io, &roots, project.output);
    }

    pub fn around(setup: Setup, path: []const u8) !?Project {
        const start = std.fs.path.dirname(path) orelse ".";
        return if (try findBuildFile(setup.arena, setup.io, start) == null) null else try open(setup, start);
    }

    pub fn runTests(project: *const Project, filter: ?[]const u8) !u8 {
        return project.runTestsIn(null, filter);
    }

    pub fn runTestsIn(project: *const Project, only: ?[]const u8, filter: ?[]const u8) !u8 {
        const arena = project.arena;
        var roots = try project.programRoots(true) orelse return 1;
        var only_tests = try project.rootsFor(project.description.tests);
        var files: std.ArrayList(tests.File) = .empty;
        for (try only_tests.packageNames()) |package| for ((try only_tests.package(package)).files) |*file| {
            if (only) |path| if (!project.sameFile(file.path, path)) continue;
            const text = try only_tests.text(file) orelse continue;
            if (!tests.mayHoldTests(text)) continue;
            const parsed = try run.readParsed(arena, project.io, file.path, project.output.err) orelse return 1;
            try files.append(arena, .{ .path = file.path, .text = text, .unit = parsed.unit });
        };
        if (only != null and files.items.len == 0) {
            try project.output.err.print("javai: {s} isn't in this project's test folder, or has no tests\n", .{only.?});
            return 1;
        }
        return run.runTests(project.gpa, arena, project.io, files.items, filter, &roots, project.output);
    }

    fn sameFile(project: *const Project, a: []const u8, b: []const u8) bool {
        if (!std.mem.eql(u8, std.fs.path.basename(a), std.fs.path.basename(b))) return false;
        const first = Dir.cwd().realPathFileAlloc(project.io, a, project.arena) catch return false;
        const second = Dir.cwd().realPathFileAlloc(project.io, b, project.arena) catch return false;
        return std.mem.eql(u8, first, second);
    }

    pub const Command = enum { run, check, @"test" };

    pub fn perform(project: *Project, command: Command, arguments: []const []const u8) !u8 {
        const name = @tagName(command);
        for (try tasksIn(project.arena, project.build.unit)) |task| {
            if (std.mem.eql(u8, task.name, name)) return project.do(try std.mem.concat(project.arena, []const u8, &.{ &.{name}, arguments }));
        }
        return project.builtin(command, arguments);
    }

    fn builtin(project: *const Project, command: Command, arguments: []const []const u8) !u8 {
        switch (command) {
            .run => return project.runProgram(arguments),
            .check => return project.check(),
            .@"test" => {
                const wanted = if (arguments.len > 0) arguments[0] else return project.runTests(null);
                return if (sources.isSource(wanted)) project.runTestsIn(wanted, if (arguments.len > 1) arguments[1] else null) else project.runTests(wanted);
            },
        }
    }

    pub fn do(project: *Project, arguments: []const []const u8) !u8 {
        const tasks = try tasksIn(project.arena, project.build.unit);
        if (arguments.len == 0) return project.listTasks(tasks);
        const task = for (tasks) |candidate| {
            if (std.mem.eql(u8, candidate.name, arguments[0])) break candidate;
        } else {
            try project.output.err.print("javai: build.java has no task called {s}\n", .{arguments[0]});
            _ = try project.listTasks(tasks);
            return 1;
        };
        const given = arguments[1..];
        if (try task.problemWith(project.arena, given)) |problem| {
            try project.output.err.print("javai: {s}\nusage: {s}\n", .{ problem, try task.usage(project.arena) });
            return 1;
        }
        return project.runBuildCode(try task.call(project.arena), given, project.output, .{ .context = project, .step = step });
    }

    fn listTasks(project: *const Project, tasks: []const Task) !u8 {
        const out = project.output.out;
        if (tasks.len == 0) {
            try out.writeAll("build.java has no tasks; add one like `void hello(Build build) { ... }`\n");
            return 0;
        }
        for (tasks) |task| try out.print("  {s}\n", .{try task.usage(project.arena)});
        return 0;
    }

    fn step(context: *anyopaque, name: []const u8, arguments: []const []const u8) anyerror!u8 {
        const project: *Project = @ptrCast(@alignCast(context));
        if (std.meta.stringToEnum(Command, name)) |command| return project.builtin(command, arguments);
        return project.execute(arguments);
    }

    fn execute(project: *const Project, command: []const []const u8) !u8 {
        try project.output.out.flush();
        try project.output.err.flush();
        var child = std.process.spawn(project.io, .{ .argv = command, .cwd = .{ .path = project.directory } }) catch return 127;
        return switch (try child.wait(project.io)) {
            .exited => |code| code,
            else => 1,
        };
    }
};

fn findBuildFile(arena: Allocator, io: std.Io, start: []const u8) !?[]const u8 {
    const here = Dir.cwd().realPathFileAlloc(io, start, arena) catch return null;
    const depth = std.mem.countScalar(u8, here, std.fs.path.sep);
    var directory: []const u8 = if (std.mem.eql(u8, start, ".")) "" else start;
    for (0..depth + 1) |_| {
        for ([_][]const u8{ "build.java", "build.javai" }) |name| {
            const path = try std.fs.path.join(arena, &.{ directory, name });
            if (Dir.cwd().access(io, path, .{})) |_| return path else |_| {}
        }
        directory = try std.fs.path.join(arena, &.{ directory, ".." });
    }
    return null;
}

fn isProjectMethod(method: ast.Method) bool {
    return std.mem.eql(u8, method.name.text, "project") and method.params.len == 0 and method.body != null and isNamed(method.return_type, "Project");
}

fn isNamed(syntax_type: ast.Type, name: []const u8) bool {
    if (syntax_type.kind != .named) return false;
    const segments = syntax_type.kind.named;
    return std.mem.eql(u8, segments[segments.len - 1].name.text, name);
}

const Task = struct {
    name: []const u8,
    params: []const ast.Param,

    const Kind = enum { build, text, int, boolean, rest };

    fn kindOf(param: ast.Param) ?Kind {
        if (param.variadic) return if (isNamed(param.type, "String")) .rest else null;
        return switch (param.type.kind) {
            .named => if (isNamed(param.type, "Build")) .build else if (isNamed(param.type, "String")) .text else null,
            .primitive => |primitive| switch (primitive) {
                .int => .int,
                .boolean => .boolean,
                else => null,
            },
            .array => |element| if (isNamed(element.*, "String")) .rest else null,
            else => null,
        };
    }

    fn isTask(method: ast.Method) bool {
        if (method.body == null or method.modifiers.flags.private or method.type_params.len > 0) return false;
        if (std.mem.eql(u8, method.name.text, "project") or std.mem.eql(u8, method.name.text, "main")) return false;
        if (method.return_type.kind != .primitive or method.return_type.kind.primitive != .void) return false;
        for (method.params, 1..) |param, position| {
            const kind = kindOf(param) orelse return false;
            if (kind == .rest and position != method.params.len) return false;
        }
        return true;
    }

    fn usage(task: Task, arena: Allocator) ![]const u8 {
        var text: std.ArrayList(u8) = .empty;
        const replaces = std.meta.stringToEnum(Project.Command, task.name) != null;
        try text.print(arena, "javai {s}{s}", .{ if (replaces) "" else "do ", task.name });
        for (task.params) |param| switch (kindOf(param).?) {
            .build => {},
            .rest => try text.print(arena, " [{s}...]", .{param.name.text}),
            else => try text.print(arena, " <{s}>", .{param.name.text}),
        };
        return text.items;
    }

    fn problemWith(task: Task, arena: Allocator, given: []const []const u8) !?[]const u8 {
        var used: usize = 0;
        for (task.params) |param| {
            const kind = kindOf(param).?;
            if (kind == .build) continue;
            if (kind == .rest) return null;
            if (used == given.len) return try std.fmt.allocPrint(arena, "{s} needs a value for {s}", .{ task.name, param.name.text });
            const value = given[used];
            used += 1;
            if (kind == .int and std.meta.isError(std.fmt.parseInt(i32, value, 10))) return try std.fmt.allocPrint(arena, "{s} should be a whole number, not {s}", .{ param.name.text, value });
            if (kind == .boolean and !std.mem.eql(u8, value, "true") and !std.mem.eql(u8, value, "false")) return try std.fmt.allocPrint(arena, "{s} should be true or false, not {s}", .{ param.name.text, value });
        }
        return if (used < given.len) try std.fmt.allocPrint(arena, "{s} doesn't know what to do with {s}", .{ task.name, given[used] }) else null;
    }

    fn call(task: Task, arena: Allocator) ![]const u8 {
        var text: std.ArrayList(u8) = .empty;
        try text.print(arena, "void main(String[] args) {{ {s}(", .{task.name});
        var used: usize = 0;
        for (task.params, 0..) |param, position| {
            if (position > 0) try text.appendSlice(arena, ", ");
            const kind = kindOf(param).?;
            switch (kind) {
                .build => try text.appendSlice(arena, "new javai.build.Build(project())"),
                .text => try text.print(arena, "args[{d}]", .{used}),
                .int => try text.print(arena, "Integer.parseInt(args[{d}])", .{used}),
                .boolean => try text.print(arena, "args[{d}].equals(\"true\")", .{used}),
                .rest => try text.print(arena, "java.util.Arrays.copyOfRange(args, {d}, args.length)", .{used}),
            }
            if (kind != .build) used += 1;
        }
        try text.appendSlice(arena, "); }");
        return text.items;
    }
};

fn tasksIn(arena: Allocator, unit: ast.CompilationUnit) ![]const Task {
    var tasks: std.ArrayList(Task) = .empty;
    for (unit.members) |member| {
        if (member == .method and Task.isTask(member.method)) try tasks.append(arena, .{ .name = member.method.name.text, .params = member.method.params });
    }
    return tasks.items;
}

const Main = struct {
    class: []const u8,
    path: []const u8,
};

fn findMains(arena: Allocator, roots: *sources.Roots) ![]const Main {
    var mains: std.ArrayList(Main) = .empty;
    for (try roots.packageNames()) |package| for ((try roots.package(package)).files) |*file| {
        const text = try roots.text(file) orelse continue;
        if (std.mem.indexOf(u8, text, "main") == null) continue;
        if (!hasMain((try syntax.parse(arena, text)).unit)) continue;
        const class = if (package.len == 0) file.name else try std.fmt.allocPrint(arena, "{s}.{s}", .{ package, file.name });
        try mains.append(arena, .{ .class = class, .path = file.path });
    };
    return mains.items;
}

fn hasMain(unit: ast.CompilationUnit) bool {
    for (unit.members) |member| switch (member) {
        .method => |method| if (isMain(method)) return true,
        .type => |decl| for (decl.members) |nested| {
            if (nested == .method and nested.method.modifiers.flags.static and isMain(nested.method)) return true;
        },
        else => {},
    };
    return false;
}

fn isMain(method: ast.Method) bool {
    if (!std.mem.eql(u8, method.name.text, "main") or method.body == null) return false;
    if (method.return_type.kind != .primitive or method.return_type.kind.primitive != .void) return false;
    return method.params.len == 0 or (method.params.len == 1 and Task.kindOf(method.params[0]) == .rest);
}

pub fn create(arena: Allocator, io: std.Io, parent: Dir, name: []const u8, output: run.Output) !u8 {
    if (!isProjectName(name)) {
        try output.err.print("javai: {s} isn't a good project name; use lowercase letters, digits and dashes\n", .{name});
        return 1;
    }
    parent.createDir(io, name, .default_dir) catch |err| {
        try output.err.print("javai: can't create {s}: {s}\n", .{ name, if (err == error.PathAlreadyExists) "it's already there" else @errorName(err) });
        return 1;
    };
    const build = try std.fmt.allocPrint(arena,
        \\import javai.build.*;
        \\
        \\Project project() {{
        \\    return Project.named("{s}")
        \\        .version("0.1.0");
        \\}}
        \\
    , .{name});
    const main = try std.fmt.allocPrint(arena,
        \\void main() {{
        \\    IO.println("Hello from {s}!");
        \\}}
        \\
    , .{name});
    const directory = try parent.openDir(io, name, .{});
    defer directory.close(io);
    try directory.createDirPath(io, "src");
    try directory.writeFile(io, .{ .sub_path = "build.java", .data = build });
    try directory.writeFile(io, .{ .sub_path = "src/Main.java", .data = main });
    try output.out.print("created {s}\n\n  cd {s}\n  javai run\n", .{ name, name });
    return 0;
}

fn isProjectName(name: []const u8) bool {
    if (name.len == 0 or !std.ascii.isLower(name[0])) return false;
    for (name) |byte| if (!std.ascii.isLower(byte) and !std.ascii.isDigit(byte) and byte != '-') return false;
    return true;
}

test "tasks are the public void functions javai can fill in" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const unit = (try syntax.parse(arena,
        \\Project project() { return null; }
        \\void release(Build b, String version, int retries, String... rest) {}
        \\void hello() {}
        \\private void helper() {}
        \\int count() { return 1; }
        \\void odd(Object o) {}
    )).unit;
    const tasks = try tasksIn(arena, unit);
    try std.testing.expectEqual(2, tasks.len);
    try std.testing.expectEqualStrings("javai do release <version> <retries> [rest...]", try tasks[0].usage(arena));
    try std.testing.expectEqualStrings("void main(String[] args) { release(new javai.build.Build(project()), args[0], Integer.parseInt(args[1]), java.util.Arrays.copyOfRange(args, 2, args.length)); }", try tasks[0].call(arena));
    try std.testing.expectEqualStrings("release needs a value for retries", (try tasks[0].problemWith(arena, &.{"1.0"})).?);
    try std.testing.expectEqualStrings("retries should be a whole number, not x", (try tasks[0].problemWith(arena, &.{ "1.0", "x" })).?);
    try std.testing.expectEqual(null, try tasks[0].problemWith(arena, &.{ "1.0", "3", "a", "b" }));
    try std.testing.expectEqualStrings("hello doesn't know what to do with x", (try tasks[1].problemWith(arena, &.{"x"})).?);
}

test "project names are safe folder names" {
    try std.testing.expect(isProjectName("json-play2"));
    try std.testing.expect(!isProjectName("../x") and !isProjectName("Json") and !isProjectName("") and !isProjectName("2fast"));
}
