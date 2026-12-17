const std = @import("std");
const ast = @import("syntax/ast.zig");
const literals = @import("check/literals.zig");
const location = @import("syntax/location.zig");
const run = @import("run.zig");
const sources = @import("sources.zig");
const syntax = @import("syntax.zig");

const Allocator = std.mem.Allocator;

const Problem = error{ Unsupported, OutOfMemory };

pub const File = struct {
    path: []const u8,
    text: []const u8,
    unit: ast.CompilationUnit,
};

const Class = struct {
    file: *const File,
    decl: *const ast.TypeDecl,
};

const Site = struct {
    file: *const File,
    span: ast.Span,
};

pub const Generated = struct {
    path: []const u8,
    lines: []const Site,
};

pub const Plan = struct {
    sources: []const run.Parsed,
    generated: []const Generated,
    count: usize,

    pub fn translate(made: *const Plan, path: []const u8, text: []const u8, offset: u32) ?run.Place {
        for (made.generated) |generated| {
            if (!std.mem.eql(u8, generated.path, path)) continue;
            const line = location.locate(text, offset).line;
            const site = generated.lines[@min(line, generated.lines.len) - 1];
            return .{ .path = site.file.path, .text = site.file.text, .span = site.span };
        }
        return null;
    }
};

pub const Failure = struct {
    site: ?Site = null,
    message: []const u8 = "",
};

pub fn mayHoldTests(text: []const u8) bool {
    for ([_][]const u8{ "@Test", "@ParameterizedTest", "@RepeatedTest" }) |marker| {
        if (std.mem.indexOf(u8, text, marker) != null) return true;
    }
    return false;
}

pub fn plan(arena: Allocator, files: []const File, filter: ?[]const u8, failure: *Failure) Problem!Plan {
    var classes: std.StringHashMapUnmanaged(Class) = .empty;
    for (files) |*file| for (file.unit.members) |member| if (member == .type) {
        try classes.put(arena, member.type.name.text, .{ .file = file, .decl = member.type });
    };
    var parsed: std.ArrayList(run.Parsed) = .empty;
    var generated: std.ArrayList(Generated) = .empty;
    var calls: std.ArrayList(u8) = .empty;
    var count: usize = 0;
    for (files, 0..) |*file, index| {
        const package = try packageOf(arena, file.unit);
        var writer: Writer = .{ .arena = arena, .file = file, .classes = classes, .filter = filter, .package = package, .failure = failure, .here = .{ .file = file, .span = .{ .start = 0, .end = 0 } } };
        try writer.writeFile(index);
        if (writer.count == 0) continue;
        count += writer.count;
        const path = try std.fmt.allocPrint(arena, "javai:tests/{d}", .{index});
        try parsed.append(arena, try parsedText(arena, path, writer.text.items));
        try generated.append(arena, .{ .path = path, .lines = writer.lines.items });
        try calls.print(arena, "{s}{s}$Tests{d}.run(runner);\n", .{ package, if (package.len > 0) "." else "", index });
    }
    const main = try std.fmt.allocPrint(arena, "final class $AllTests {{ static void main(String[] args) {{ javai.test.Runner runner = new javai.test.Runner();\n{s}runner.finish(); }} }}", .{calls.items});
    try parsed.insert(arena, 0, try parsedText(arena, "javai:tests/main", main));
    return .{ .sources = parsed.items, .generated = generated.items, .count = count };
}

fn parsedText(arena: Allocator, path: []const u8, text: []const u8) Allocator.Error!run.Parsed {
    const result = try syntax.parse(arena, text);
    if (result.diagnostics.len > 0) std.debug.panic("generated tests failed to parse: {s}\n{s}", .{ result.diagnostics[0].message, text });
    return .{ .path = path, .unit = result.unit, .text = text, .trusted = true };
}

fn packageOf(arena: Allocator, unit: ast.CompilationUnit) Allocator.Error![]const u8 {
    const package = unit.package orelse return "";
    const names = try arena.alloc([]const u8, package.name.parts.len);
    for (package.name.parts, names) |part, *name| name.* = part.text;
    return std.mem.join(arena, ".", names);
}

const Level = struct {
    type: []const u8,
    decl: *const ast.TypeDecl,
    methods: []const Inherited,
};

const Inherited = struct {
    file: *const File,
    method: *const ast.Method,
};

const Writer = struct {
    arena: Allocator,
    file: *const File,
    classes: std.StringHashMapUnmanaged(Class),
    filter: ?[]const u8,
    package: []const u8,
    failure: *Failure,
    here: Site,
    text: std.ArrayList(u8) = .empty,
    lines: std.ArrayList(Site) = .empty,
    count: usize = 0,

    fn line(w: *Writer, comptime format: []const u8, args: anytype) Allocator.Error!void {
        const start = w.text.items.len;
        try w.text.print(w.arena, format ++ "\n", args);
        for (w.text.items[start..]) |byte| if (byte == '\n') try w.lines.append(w.arena, w.here);
    }

    fn fail(w: *Writer, span: ast.Span, comptime format: []const u8, args: anytype) Problem {
        w.failure.* = .{ .site = .{ .file = w.here.file, .span = span }, .message = try std.fmt.allocPrint(w.arena, format, args) };
        return error.Unsupported;
    }

    fn writeFile(w: *Writer, index: usize) Problem!void {
        if (w.package.len > 0) try w.line("package {s};", .{w.package});
        for (w.file.unit.imports) |import| try w.line("{s}", .{w.file.text[import.span.start..import.span.end]});
        try w.line("final class $Tests{d} {{ static void run(javai.test.Runner $runner) {{", .{index});
        for (w.file.unit.members) |member| if (member == .type) try w.writeClass(member.type, member.type.name.text, &.{});
        try w.line("}} }}", .{});
    }

    fn writeClass(w: *Writer, decl: *const ast.TypeDecl, name: []const u8, outer: []const Level) Problem!void {
        if (decl.kind != .class and decl.kind != .record) return;
        const nested = annotation(decl.modifiers, "Nested") != null;
        const parents: []const Level = if (nested) outer else &.{};
        const methods = try w.methodsOf(.{ .file = w.file, .decl = decl });
        const levels = try std.mem.concat(w.arena, Level, &.{ parents, &.{.{ .type = name, .decl = decl, .methods = methods }} });
        if (!decl.modifiers.flags.abstract) try w.writeTests(decl, name, levels);
        for (decl.members) |member| if (member == .type) {
            try w.writeClass(member.type, try std.fmt.allocPrint(w.arena, "{s}.{s}", .{ name, member.type.name.text }), levels);
        };
    }

    fn methodsOf(w: *Writer, class: Class) Problem![]const Inherited {
        var found: std.ArrayList(Inherited) = .empty;
        if (class.decl.kind == .class and class.decl.extends.len > 0) {
            if (simpleName(class.decl.extends[0])) |parent| if (w.classes.get(parent)) |super| if (super.decl != class.decl) {
                for (try w.methodsOf(super)) |inherited| {
                    const overridden = for (class.decl.members) |*member| {
                        if (member.* == .method and std.mem.eql(u8, member.method.name.text, inherited.method.name.text) and member.method.params.len == inherited.method.params.len) break true;
                    } else false;
                    if (!overridden) try found.append(w.arena, inherited);
                }
            };
        }
        for (class.decl.members) |*member| if (member.* == .method) try found.append(w.arena, .{ .file = class.file, .method = &member.method });
        return found.items;
    }

    fn writeTests(w: *Writer, decl: *const ast.TypeDecl, name: []const u8, levels: []const Level) Problem!void {
        const level = levels[levels.len - 1];
        var tests: std.ArrayList(Inherited) = .empty;
        for (level.methods) |entry| {
            w.here = .{ .file = entry.file, .span = entry.method.name.span };
            for ([_][]const u8{ "TestFactory", "TestTemplate" }) |unsupported| if (annotation(entry.method.modifiers, unsupported)) |found| {
                return w.fail(found.span, "@{s} isn't supported", .{unsupported});
            };
            if (isTest(entry.method) and w.wanted(name, entry.method.name.text)) try tests.append(w.arena, entry);
        }
        if (tests.items.len == 0) return;
        w.here = .{ .file = w.file, .span = decl.name.span };
        if (annotation(decl.modifiers, "ExtendWith")) |found| return w.fail(found.span, "@ExtendWith isn't supported, since there's no extension model; use a plain helper or @BeforeEach", .{});
        if (annotation(decl.modifiers, "TestInstance")) |found| return w.fail(found.span, "@TestInstance isn't supported; every test gets its own object", .{});
        try w.line("$runner.open({s});", .{try w.displayName(decl.modifiers, if (w.package.len > 0) try std.fmt.allocPrint(w.arena, "{s}.{s}", .{ w.package, name }) else name)});
        const class_reason = disabledReason(w.file, decl.modifiers);
        const prepares = class_reason == null and try w.writeSetup(level);
        for (tests.items) |entry| try w.writeTest(entry, levels, class_reason orelse disabledReason(entry.file, entry.method.modifiers));
        if (class_reason == null) try w.writeTeardown(level);
        if (prepares) try w.line("}}", .{});
        try w.line("$runner.close();", .{});
    }

    fn wanted(w: *const Writer, class: []const u8, method: []const u8) bool {
        const filter = w.filter orelse return true;
        var buffer: [512]u8 = undefined;
        const full = std.fmt.bufPrint(&buffer, "{s}.{s}.{s}", .{ w.package, class, method }) catch return true;
        return std.mem.indexOf(u8, full, filter) != null;
    }

    fn writeSetup(w: *Writer, level: Level) Problem!bool {
        const calls = try w.hookCalls(level, "BeforeAll", level.type, .first_to_last);
        if (calls.len == 0) return false;
        try w.line("if ($runner.prepare({s}, () -> {{ {s} }})) {{", .{ try w.place(), calls });
        return true;
    }

    fn writeTeardown(w: *Writer, level: Level) Problem!void {
        const calls = try w.hookCalls(level, "AfterAll", level.type, .last_to_first);
        if (calls.len > 0) try w.line("$runner.prepare({s}, () -> {{ {s} }});", .{ try w.place(), calls });
    }

    fn hookCalls(w: *Writer, level: Level, name: []const u8, target: []const u8, order: enum { first_to_last, last_to_first }) Problem![]const u8 {
        var calls: std.ArrayList(u8) = .empty;
        for (0..level.methods.len) |step| {
            const entry = level.methods[if (order == .first_to_last) step else level.methods.len - 1 - step];
            if (annotation(entry.method.modifiers, name) == null) continue;
            w.here = .{ .file = entry.file, .span = entry.method.name.span };
            try calls.print(w.arena, "{s}.{s}(); ", .{ target, entry.method.name.text });
        }
        return calls.items;
    }

    fn place(w: *Writer) Allocator.Error![]const u8 {
        const at = location.locate(w.here.file.text, w.here.span.start);
        return quoted(w.arena, try std.fmt.allocPrint(w.arena, "{s}:{d}", .{ w.here.file.path, at.line }));
    }

    fn displayName(w: *Writer, modifiers: ast.Modifiers, fallback: []const u8) Allocator.Error![]const u8 {
        const given = annotation(modifiers, "DisplayName") orelse return quoted(w.arena, fallback);
        const value = valueNamed(given, "value") orelse return quoted(w.arena, fallback);
        return if (value == .expr) textOf(w.here.file, value.expr.span) else quoted(w.arena, fallback);
    }

    fn writeTest(w: *Writer, entry: Inherited, levels: []const Level, reason: ?[]const u8) Problem!void {
        const method = entry.method;
        const name = blk: {
            w.here = .{ .file = entry.file, .span = method.name.span };
            break :blk try w.displayName(method.modifiers, method.name.text);
        };
        w.count += 1;
        if (reason) |given| return w.line("$runner.skip({s}, {s});", .{ name, given });
        if (annotation(method.modifiers, "ParameterizedTest") != null) return w.writeSources(entry, levels, name);
        if (method.params.len > 0) return w.fail(method.params[0].name.span, "a @Test can't take parameters; use @ParameterizedTest with a source", .{});
        if (annotation(method.modifiers, "RepeatedTest")) |repeated| {
            const times = valueNamed(repeated, "value") orelse return w.fail(repeated.span, "@RepeatedTest needs a number", .{});
            if (times != .expr) return w.fail(repeated.span, "@RepeatedTest needs a number", .{});
            return w.line("for (int $i = 1; $i <= {s}; $i++) $runner.test({s} + \" [\" + $i + \"]\", {s}, () -> {{ {s} }});", .{ textOf(entry.file, times.expr.span), name, try w.place(), try w.body(levels, method.name.text, "") });
        }
        try w.line("$runner.test({s}, {s}, () -> {{ {s} }});", .{ name, try w.place(), try w.body(levels, method.name.text, "") });
    }

    fn body(w: *Writer, levels: []const Level, method: []const u8, arguments: []const u8) Problem![]const u8 {
        const here = w.here;
        defer w.here = here;
        var code: std.ArrayList(u8) = .empty;
        for (levels, 0..) |level, depth| {
            if (depth == 0) {
                try code.print(w.arena, "{s} $0 = new {s}(); ", .{ level.type, level.type });
            } else try code.print(w.arena, "{s} ${d} = ${d}.new {s}(); ", .{ level.type, depth, depth - 1, level.decl.name.text });
        }
        var after: std.ArrayList(u8) = .empty;
        for (0..levels.len) |step| {
            const depth = levels.len - 1 - step;
            try after.appendSlice(w.arena, try w.hookCalls(levels[depth], "AfterEach", try std.fmt.allocPrint(w.arena, "${d}", .{depth}), .last_to_first));
        }
        if (after.items.len > 0) try code.appendSlice(w.arena, "try { ");
        for (levels, 0..) |level, depth| try code.appendSlice(w.arena, try w.hookCalls(level, "BeforeEach", try std.fmt.allocPrint(w.arena, "${d}", .{depth}), .first_to_last));
        try code.print(w.arena, "${d}.{s}({s});", .{ levels.len - 1, method, arguments });
        if (after.items.len > 0) try code.print(w.arena, " }} finally {{ {s}}}", .{after.items});
        return code.items;
    }

    fn writeSources(w: *Writer, entry: Inherited, levels: []const Level, name: []const u8) Problem!void {
        const method = entry.method;
        if (method.params.len == 0) return w.fail(method.name.span, "a @ParameterizedTest needs a parameter", .{});
        var found = false;
        for (method.modifiers.annotations) |source| {
            const kind = lastName(source);
            if (std.mem.eql(u8, kind, "ValueSource")) {
                try w.valueSource(entry, levels, name, source);
            } else if (std.mem.eql(u8, kind, "CsvSource")) {
                try w.csvSource(entry, levels, name, source);
            } else if (std.mem.eql(u8, kind, "MethodSource")) {
                try w.methodSource(entry, levels, name, source);
            } else if (std.mem.eql(u8, kind, "EnumSource")) {
                if (source.arguments == .named) return w.fail(source.span, "@EnumSource only works for every constant of the parameter's type so far", .{});
                try w.loopOver(levels, entry, name, try std.fmt.allocPrint(w.arena, "{s}.values()", .{typeText(entry.file, method.params[0])}), "$item");
            } else if (std.mem.endsWith(u8, kind, "Source")) {
                return w.fail(source.span, "@{s} isn't supported yet", .{kind});
            } else continue;
            found = true;
        }
        if (!found) return w.fail(method.name.span, "a @ParameterizedTest needs a source, like @ValueSource or @MethodSource", .{});
    }

    fn loopOver(w: *Writer, levels: []const Level, entry: Inherited, name: []const u8, items: []const u8, arguments: []const u8) Problem!void {
        try w.line("{{ int $count = 0; for (var $item : {s}) {{ int $at = ++$count; $runner.test({s} + \" [\" + $at + \"] \" + javai.test.Diff.show($item), {s}, () -> {{ {s} }}); }} }}", .{
            items, name, try w.place(), try w.body(levels, entry.method.name.text, arguments),
        });
    }

    fn one(w: *Writer, levels: []const Level, entry: Inherited, name: []const u8, position: usize, shown: []const u8, arguments: []const u8) Problem!void {
        try w.line("$runner.test({s} + \" [{d}] \" + {s}, {s}, () -> {{ {s} }});", .{ name, position, shown, try w.place(), try w.body(levels, entry.method.name.text, arguments) });
    }

    fn valueSource(w: *Writer, entry: Inherited, levels: []const Level, name: []const u8, source: ast.Annotation) Problem!void {
        if (entry.method.params.len != 1) return w.fail(source.span, "@ValueSource fills one parameter, and {s} has {d}", .{ entry.method.name.text, entry.method.params.len });
        if (source.arguments != .named or source.arguments.named.len != 1) return w.fail(source.span, "@ValueSource needs one list, like ints = {{1, 2}}", .{});
        for (try elements(w.arena, source.arguments.named[0].value), 1..) |element, position| {
            if (element != .expr) return w.fail(source.span, "@ValueSource takes plain values", .{});
            const code = textOf(entry.file, element.expr.span);
            try w.one(levels, entry, name, position, try std.fmt.allocPrint(w.arena, "javai.test.Diff.show({s})", .{code}), code);
        }
    }

    fn csvSource(w: *Writer, entry: Inherited, levels: []const Level, name: []const u8, source: ast.Annotation) Problem!void {
        const params = entry.method.params;
        const given = valueNamed(source, "value") orelse valueNamed(source, "textBlock") orelse return w.fail(source.span, "@CsvSource needs its rows as strings", .{});
        if (source.arguments == .named and source.arguments.named.len > 1) return w.fail(source.span, "@CsvSource options aren't supported yet", .{});
        var rows: std.ArrayList([]const u8) = .empty;
        for (try elements(w.arena, given)) |element| {
            const text = try w.stringValue(element, source.span);
            if (valueNamed(source, "textBlock") == null) {
                try rows.append(w.arena, text);
                continue;
            }
            var split = std.mem.splitScalar(u8, text, '\n');
            while (split.next()) |row| if (std.mem.trim(u8, row, " \t\r").len > 0) try rows.append(w.arena, row);
        }
        for (rows.items, 1..) |row, position| {
            const cells = try csvCells(w.arena, row);
            if (cells.len < params.len) return w.fail(source.span, "row {d} has {d} value{s}, and {s} needs {d}", .{ position, cells.len, if (cells.len == 1) "" else "s", entry.method.name.text, params.len });
            var arguments: std.ArrayList(u8) = .empty;
            for (params, cells[0..params.len], 0..) |param, cell, index| {
                if (index > 0) try arguments.appendSlice(w.arena, ", ");
                try arguments.appendSlice(w.arena, try w.converted(entry.file, param, cell));
            }
            try w.one(levels, entry, name, position, try quoted(w.arena, row), arguments.items);
        }
    }

    fn converted(w: *Writer, file: *const File, param: ast.Param, cell: ?[]const u8) Allocator.Error![]const u8 {
        const text = cell orelse return "null";
        const literal = try quoted(w.arena, text);
        const name = typeText(file, param);
        const conversions = [_]struct { []const u8, []const u8, []const u8, []const u8 }{
            .{ "int", "Integer", "Integer.parseInt(", ")" },
            .{ "long", "Long", "Long.parseLong(", ")" },
            .{ "short", "Short", "(short) Integer.parseInt(", ")" },
            .{ "byte", "Byte", "(byte) Integer.parseInt(", ")" },
            .{ "double", "Double", "Double.parseDouble(", ")" },
            .{ "float", "Float", "(float) Double.parseDouble(", ")" },
            .{ "boolean", "Boolean", "", ".equals(\"true\")" },
            .{ "char", "Character", "", ".charAt(0)" },
            .{ "String", "Object", "", "" },
        };
        for (conversions) |conversion| {
            const primitive, const box, const before, const after = conversion;
            if (std.mem.eql(u8, name, primitive) or std.mem.eql(u8, name, box)) return std.mem.concat(w.arena, u8, &.{ before, literal, after });
        }
        return std.fmt.allocPrint(w.arena, "{s}.valueOf({s})", .{ name, literal });
    }

    fn methodSource(w: *Writer, entry: Inherited, levels: []const Level, name: []const u8, source: ast.Annotation) Problem!void {
        const given = valueNamed(source, "value");
        const names = if (given) |value| try elements(w.arena, value) else &.{};
        if (names.len == 0) return w.factory(entry, levels, name, source.span, entry.method.name.text);
        for (names) |element| try w.factory(entry, levels, name, source.span, try w.stringValue(element, source.span));
    }

    fn factory(w: *Writer, entry: Inherited, levels: []const Level, name: []const u8, span: ast.Span, factory_name: []const u8) Problem!void {
        const params = entry.method.params;
        const level = levels[levels.len - 1];
        const split = std.mem.indexOfScalar(u8, factory_name, '#');
        const call = if (split) |at|
            try std.fmt.allocPrint(w.arena, "{s}.{s}()", .{ factory_name[0..at], factory_name[at + 1 ..] })
        else
            try std.fmt.allocPrint(w.arena, "{s}.{s}()", .{ level.type, factory_name });
        const unpacks = for (level.methods) |candidate| {
            if (!std.mem.eql(u8, candidate.method.name.text, factory_name) or candidate.method.params.len > 0) continue;
            break std.mem.indexOf(u8, textOf(candidate.file, candidate.method.return_type.span), "Arguments") != null;
        } else if (split == null) return w.fail(span, "there's no method {s}() in {s}", .{ factory_name, level.type }) else params.len > 1;
        if (!unpacks) {
            if (params.len > 1) return w.fail(span, "{s} takes {d} parameters, so {s}() has to return Arguments", .{ entry.method.name.text, params.len, factory_name });
            return w.loopOver(levels, entry, name, call, "$item");
        }
        var arguments: std.ArrayList(u8) = .empty;
        for (params, 0..) |param, index| try arguments.print(w.arena, "{s}({s}) $item.get()[{d}]", .{ if (index > 0) ", " else "", typeText(entry.file, param), index });
        try w.line("{{ int $count = 0; for (var $item : {s}) {{ int $at = ++$count; $runner.test({s} + \" [\" + $at + \"] \" + javai.test.Runner.row($item.get()), {s}, () -> {{ {s} }}); }} }}", .{
            call, name, try w.place(), try w.body(levels, entry.method.name.text, arguments.items),
        });
    }

    fn stringValue(w: *Writer, element: ast.ElementValue, span: ast.Span) Problem![]const u8 {
        const literal = if (element == .expr and element.expr.kind == .literal) element.expr.kind.literal else return w.fail(span, "this annotation needs plain string literals", .{});
        const units = switch (literal.kind) {
            .string => literals.decodeString(w.arena, literal.text),
            .text_block => literals.decodeTextBlock(w.arena, literal.text),
            else => return w.fail(span, "this annotation needs plain string literals", .{}),
        } catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else w.fail(span, "this string isn't valid", .{});
        return std.unicode.wtf16LeToWtf8Alloc(w.arena, units);
    }
};

fn isTest(method: *const ast.Method) bool {
    for ([_][]const u8{ "Test", "ParameterizedTest", "RepeatedTest" }) |name| if (annotation(method.modifiers, name) != null) return true;
    return false;
}

fn disabledReason(file: *const File, modifiers: ast.Modifiers) ?[]const u8 {
    const disabled = annotation(modifiers, "Disabled") orelse return null;
    const value = valueNamed(disabled, "value") orelse return "\"\"";
    return if (value == .expr) textOf(file, value.expr.span) else "\"\"";
}

fn annotation(modifiers: ast.Modifiers, name: []const u8) ?ast.Annotation {
    for (modifiers.annotations) |candidate| if (std.mem.eql(u8, lastName(candidate), name)) return candidate;
    return null;
}

fn lastName(candidate: ast.Annotation) []const u8 {
    return candidate.name.parts[candidate.name.parts.len - 1].text;
}

fn valueNamed(candidate: ast.Annotation, name: []const u8) ?ast.ElementValue {
    return switch (candidate.arguments) {
        .marker => null,
        .single => |value| if (std.mem.eql(u8, name, "value")) value else null,
        .named => |pairs| for (pairs) |pair| {
            if (std.mem.eql(u8, pair.name.text, name)) break pair.value;
        } else null,
    };
}

fn elements(arena: Allocator, value: ast.ElementValue) Allocator.Error![]const ast.ElementValue {
    return if (value == .array) value.array else arena.dupe(ast.ElementValue, &.{value});
}

fn textOf(file: *const File, span: ast.Span) []const u8 {
    return file.text[span.start..span.end];
}

fn typeText(file: *const File, param: ast.Param) []const u8 {
    return textOf(file, param.type.span);
}

fn simpleName(syntax_type: ast.Type) ?[]const u8 {
    if (syntax_type.kind != .named) return null;
    const segments = syntax_type.kind.named;
    return segments[segments.len - 1].name.text;
}

fn quoted(arena: Allocator, text: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.append(arena, '"');
    for (text) |byte| switch (byte) {
        '"', '\\' => try out.appendSlice(arena, &.{ '\\', byte }),
        '\n' => try out.appendSlice(arena, "\\n"),
        '\r' => try out.appendSlice(arena, "\\r"),
        '\t' => try out.appendSlice(arena, "\\t"),
        else => try out.append(arena, byte),
    };
    try out.append(arena, '"');
    return out.items;
}

fn csvCells(arena: Allocator, row: []const u8) Allocator.Error![]const ?[]const u8 {
    var cells: std.ArrayList(?[]const u8) = .empty;
    var at: usize = 0;
    while (true) {
        while (at < row.len and (row[at] == ' ' or row[at] == '\t')) at += 1;
        if (at < row.len and row[at] == '\'') {
            var cell: std.ArrayList(u8) = .empty;
            at += 1;
            while (at < row.len) : (at += 1) {
                if (row[at] == '\'') {
                    if (at + 1 == row.len or row[at + 1] != '\'') break;
                    at += 1;
                }
                try cell.append(arena, row[at]);
            }
            try cells.append(arena, cell.items);
            at = std.mem.indexOfScalarPos(u8, row, @min(at, row.len), ',') orelse return cells.items;
        } else {
            const end = std.mem.indexOfScalarPos(u8, row, at, ',') orelse row.len;
            const cell = std.mem.trim(u8, row[at..end], " \t\r");
            try cells.append(arena, if (cell.len > 0) cell else null);
            if (end == row.len) return cells.items;
            at = end;
        }
        at += 1;
    }
}

test "csv rows split like JUnit's" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const cells = try csvCells(arena_state.allocator(), " a b , 'x, ''y''' ,, '' ,9");
    try std.testing.expectEqual(5, cells.len);
    try std.testing.expectEqualStrings("a b", cells[0].?);
    try std.testing.expectEqualStrings("x, 'y'", cells[1].?);
    try std.testing.expectEqual(null, cells[2]);
    try std.testing.expectEqualStrings("", cells[3].?);
    try std.testing.expectEqualStrings("9", cells[4].?);
}
