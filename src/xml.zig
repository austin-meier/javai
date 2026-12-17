const std = @import("std");

const Allocator = std.mem.Allocator;

pub const Error = error{ InvalidXml, OutOfMemory };

const max_depth = 100;

pub const Node = struct {
    name: []const u8,
    text: []const u8 = "",
    children: []const Node = &.{},

    pub fn child(node: Node, name: []const u8) ?Node {
        for (node.children) |candidate| if (std.mem.eql(u8, candidate.name, name)) return candidate;
        return null;
    }

    pub fn textAt(node: Node, name: []const u8) ?[]const u8 {
        return if (node.child(name)) |found| found.text else null;
    }

    pub fn childrenAt(node: Node, name: []const u8) []const Node {
        return if (node.child(name)) |found| found.children else &.{};
    }
};

pub fn parse(arena: Allocator, text: []const u8) Error!Node {
    var parser: Parser = .{ .arena = arena, .text = text };
    try parser.skipMisc();
    return parser.element(0);
}

const Parser = struct {
    arena: Allocator,
    text: []const u8,
    at: usize = 0,

    fn startsWith(p: *const Parser, wanted: []const u8) bool {
        return std.mem.startsWith(u8, p.text[p.at..], wanted);
    }

    fn skipPast(p: *Parser, end: []const u8) Error!void {
        const found = std.mem.indexOfPos(u8, p.text, p.at, end) orelse return error.InvalidXml;
        p.at = found + end.len;
    }

    fn skipMisc(p: *Parser) Error!void {
        while (p.at < p.text.len) {
            if (p.startsWith("<?")) {
                try p.skipPast("?>");
            } else if (p.startsWith("<!--")) {
                try p.skipPast("-->");
            } else if (p.startsWith("<!")) {
                try p.skipPast(">");
            } else if (p.startsWith("<")) {
                return;
            } else p.at += 1;
        }
        return error.InvalidXml;
    }

    fn element(p: *Parser, depth: usize) Error!Node {
        if (depth > max_depth or !p.startsWith("<")) return error.InvalidXml;
        p.at += 1;
        const name = try p.tagName();
        if (try p.skipAttributes()) return .{ .name = name };
        var content: std.ArrayList(u8) = .empty;
        var children: std.ArrayList(Node) = .empty;
        while (true) {
            if (p.at >= p.text.len) return error.InvalidXml;
            if (p.startsWith("</")) {
                p.at += 2;
                if (!std.mem.eql(u8, try p.tagName(), name)) return error.InvalidXml;
                try p.skipPast(">");
                return .{ .name = name, .text = std.mem.trim(u8, content.items, " \t\r\n"), .children = children.items };
            }
            if (p.startsWith("<!--")) {
                try p.skipPast("-->");
            } else if (p.startsWith("<![CDATA[")) {
                const start = p.at + "<![CDATA[".len;
                try p.skipPast("]]>");
                try content.appendSlice(p.arena, p.text[start .. p.at - "]]>".len]);
            } else if (p.startsWith("<?")) {
                try p.skipPast("?>");
            } else if (p.startsWith("<")) {
                try children.append(p.arena, try p.element(depth + 1));
            } else try p.character(&content);
        }
    }

    fn tagName(p: *Parser) Error![]const u8 {
        const start = p.at;
        while (p.at < p.text.len and std.mem.indexOfScalar(u8, " \t\r\n/>", p.text[p.at]) == null) p.at += 1;
        const full = p.text[start..p.at];
        const local = full[if (std.mem.lastIndexOfScalar(u8, full, ':')) |colon| colon + 1 else 0..];
        return if (local.len > 0) local else error.InvalidXml;
    }

    fn skipAttributes(p: *Parser) Error!bool {
        while (p.at < p.text.len) : (p.at += 1) switch (p.text[p.at]) {
            '"', '\'' => |quote| p.at = std.mem.indexOfScalarPos(u8, p.text, p.at + 1, quote) orelse return error.InvalidXml,
            '>' => {
                p.at += 1;
                return p.text[p.at - 2] == '/';
            },
            else => {},
        };
        return error.InvalidXml;
    }

    fn character(p: *Parser, content: *std.ArrayList(u8)) Error!void {
        if (p.text[p.at] != '&') {
            try content.append(p.arena, p.text[p.at]);
            p.at += 1;
            return;
        }
        const end = std.mem.indexOfScalarPos(u8, p.text, p.at, ';') orelse return error.InvalidXml;
        const name = p.text[p.at + 1 .. end];
        p.at = end + 1;
        const known = [_]struct { []const u8, u21 }{ .{ "amp", '&' }, .{ "lt", '<' }, .{ "gt", '>' }, .{ "quot", '"' }, .{ "apos", '\'' } };
        const code = for (known) |entity| {
            if (std.mem.eql(u8, entity[0], name)) break entity[1];
        } else numbered(name) orelse {
            try content.print(p.arena, "&{s};", .{name});
            return;
        };
        var buffer: [4]u8 = undefined;
        const length = std.unicode.utf8Encode(code, &buffer) catch return error.InvalidXml;
        try content.appendSlice(p.arena, buffer[0..length]);
    }

    fn numbered(name: []const u8) ?u21 {
        if (std.mem.startsWith(u8, name, "#x")) return std.fmt.parseInt(u21, name[2..], 16) catch null;
        if (std.mem.startsWith(u8, name, "#")) return std.fmt.parseInt(u21, name[1..], 10) catch null;
        return null;
    }
};

test "elements, text, entities and the things to skip" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const root = try parse(arena,
        \\<?xml version="1.0"?>
        \\<!DOCTYPE x>
        \\<!-- hi <a> -->
        \\<m:project xmlns:m="http://x/>" a='>'>
        \\  <name> Fish &amp; &#67;hips &copy; </name><!-- x --><empty/><empty2 a="b" />
        \\  <list><item>1</item><item><![CDATA[<2>]]></item></list>
        \\</m:project>
    );
    try std.testing.expectEqualStrings("project", root.name);
    try std.testing.expectEqualStrings("Fish & Chips &copy;", root.textAt("name").?);
    try std.testing.expectEqual(4, root.children.len);
    try std.testing.expectEqualStrings("<2>", root.childrenAt("list")[1].text);
    for ([_][]const u8{ "", "<a>", "<a></b>", "<a", "text" }) |broken| try std.testing.expectError(error.InvalidXml, parse(arena, broken));
}
