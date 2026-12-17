const std = @import("std");

pub const Error = error{ InvalidLiteral, OutOfRange, OutOfMemory };

pub const Integer = struct {
    value: u64,
    is_long: bool,
    is_decimal: bool,
};

pub const Floating = union(enum) {
    float: f32,
    double: f64,
};

pub fn parseInteger(text: []const u8) Error!Integer {
    const is_long = std.ascii.endsWithIgnoreCase(text, "l");
    const body = if (is_long) text[0 .. text.len - 1] else text;
    const radix: u8, const digits = radixAndDigits(body);
    if (digits.len == 0 or digits[0] == '_' or digits[digits.len - 1] == '_') return error.InvalidLiteral;
    var value: u64 = 0;
    for (digits) |c| {
        if (c == '_') continue;
        const digit = std.fmt.charToDigit(c, radix) catch return error.InvalidLiteral;
        value = std.math.mul(u64, value, radix) catch return error.OutOfRange;
        value = std.math.add(u64, value, digit) catch return error.OutOfRange;
    }
    const is_decimal = radix == 10;
    const limit: u64 = switch (is_long) {
        true => if (is_decimal) 1 << 63 else std.math.maxInt(u64),
        false => if (is_decimal) 1 << 31 else std.math.maxInt(u32),
    };
    if (value > limit) return error.OutOfRange;
    return .{ .value = value, .is_long = is_long, .is_decimal = is_decimal };
}

fn radixAndDigits(body: []const u8) struct { u8, []const u8 } {
    if (body.len > 2 and body[0] == '0' and (body[1] == 'x' or body[1] == 'X')) return .{ 16, body[2..] };
    if (body.len > 2 and body[0] == '0' and (body[1] == 'b' or body[1] == 'B')) return .{ 2, body[2..] };
    if (body.len > 1 and body[0] == '0') return .{ 8, std.mem.trimStart(u8, body[1..], "_") };
    return .{ 10, body };
}

pub fn parseFloating(text: []const u8) Error!Floating {
    var buffer: [128]u8 = undefined;
    const last = text[text.len - 1];
    const is_float = last == 'f' or last == 'F';
    const has_suffix = is_float or last == 'd' or last == 'D';
    const body = if (has_suffix) text[0 .. text.len - 1] else text;
    if (body.len > buffer.len) return error.InvalidLiteral;
    var length: usize = 0;
    for (body) |c| {
        if (c == '_') continue;
        buffer[length] = c;
        length += 1;
    }
    const cleaned = buffer[0..length];
    if (is_float) return .{ .float = std.fmt.parseFloat(f32, cleaned) catch return error.InvalidLiteral };
    return .{ .double = std.fmt.parseFloat(f64, cleaned) catch return error.InvalidLiteral };
}

pub fn decodeChar(gpa: std.mem.Allocator, text: []const u8) Error!u16 {
    const units = try decodeEscaped(gpa, text[1 .. text.len - 1], .string);
    defer gpa.free(units);
    if (units.len != 1) return error.InvalidLiteral;
    return units[0];
}

pub fn decodeString(gpa: std.mem.Allocator, text: []const u8) Error![]u16 {
    return decodeEscaped(gpa, text[1 .. text.len - 1], .string);
}

pub fn decodeTextBlock(gpa: std.mem.Allocator, text: []const u8) Error![]u16 {
    const content = try textBlockContent(gpa, text);
    defer gpa.free(content);
    return decodeEscaped(gpa, content, .text_block);
}

const EscapeMode = enum { string, text_block };

fn decodeEscaped(gpa: std.mem.Allocator, raw: []const u8, mode: EscapeMode) Error![]u16 {
    var units: std.ArrayList(u16) = .empty;
    errdefer units.deinit(gpa);
    var i: usize = 0;
    while (i < raw.len) {
        if (raw[i] != '\\') {
            const length = std.unicode.utf8ByteSequenceLength(raw[i]) catch return error.InvalidLiteral;
            if (i + length > raw.len) return error.InvalidLiteral;
            const codepoint = std.unicode.utf8Decode(raw[i .. i + length]) catch return error.InvalidLiteral;
            try appendCodepoint(gpa, &units, codepoint);
            i += length;
            continue;
        }
        if (i + 1 >= raw.len) return error.InvalidLiteral;
        const escape = raw[i + 1];
        i += 2;
        switch (escape) {
            'b' => try units.append(gpa, 0x08),
            't' => try units.append(gpa, '\t'),
            'n' => try units.append(gpa, '\n'),
            'f' => try units.append(gpa, 0x0c),
            'r' => try units.append(gpa, '\r'),
            's' => try units.append(gpa, ' '),
            '"', '\'', '\\' => try units.append(gpa, escape),
            '\n' => if (mode != .text_block) return error.InvalidLiteral,
            'u' => {
                while (i < raw.len and raw[i] == 'u') i += 1;
                if (i + 4 > raw.len) return error.InvalidLiteral;
                const unit = std.fmt.parseInt(u16, raw[i .. i + 4], 16) catch return error.InvalidLiteral;
                try units.append(gpa, unit);
                i += 4;
            },
            '0'...'7' => {
                const max_digits: usize = if (escape <= '3') 3 else 2;
                var value: u16 = escape - '0';
                var digits: usize = 1;
                while (digits < max_digits and i < raw.len and raw[i] >= '0' and raw[i] <= '7') : (digits += 1) {
                    value = value * 8 + (raw[i] - '0');
                    i += 1;
                }
                try units.append(gpa, value);
            },
            else => return error.InvalidLiteral,
        }
    }
    return units.toOwnedSlice(gpa);
}

fn appendCodepoint(gpa: std.mem.Allocator, units: *std.ArrayList(u16), codepoint: u21) Error!void {
    if (codepoint < 0x10000) return units.append(gpa, @intCast(codepoint));
    const offset = codepoint - 0x10000;
    try units.append(gpa, @intCast(0xD800 + (offset >> 10)));
    try units.append(gpa, @intCast(0xDC00 + (offset & 0x3FF)));
}

fn textBlockContent(gpa: std.mem.Allocator, text: []const u8) Error![]u8 {
    const inner = text[3 .. text.len - 3];
    const first_newline = std.mem.indexOfAny(u8, inner, "\r\n") orelse return error.InvalidLiteral;
    var rest = inner[first_newline..];
    rest = if (std.mem.startsWith(u8, rest, "\r\n")) rest[2..] else rest[1..];

    var normalized: std.ArrayList(u8) = .empty;
    defer normalized.deinit(gpa);
    var i: usize = 0;
    while (i < rest.len) : (i += 1) {
        if (rest[i] == '\r') {
            try normalized.append(gpa, '\n');
            if (i + 1 < rest.len and rest[i + 1] == '\n') i += 1;
        } else try normalized.append(gpa, rest[i]);
    }

    var lines: std.ArrayList([]const u8) = .empty;
    defer lines.deinit(gpa);
    var iterator = std.mem.splitScalar(u8, normalized.items, '\n');
    while (iterator.next()) |line| try lines.append(gpa, line);

    const last_index = lines.items.len - 1;
    var indent: usize = std.math.maxInt(usize);
    for (lines.items, 0..) |line, index| {
        if (isBlank(line) and index != last_index) continue;
        indent = @min(indent, leadingWhitespace(line));
    }

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    for (lines.items, 0..) |line, index| {
        if (index > 0) try out.append(gpa, '\n');
        if (isBlank(line)) continue;
        const stripped = line[@min(indent, line.len)..];
        try out.appendSlice(gpa, std.mem.trimEnd(u8, stripped, " \t\x0c"));
    }
    return out.toOwnedSlice(gpa);
}

fn isBlank(line: []const u8) bool {
    return leadingWhitespace(line) == line.len;
}

fn leadingWhitespace(line: []const u8) usize {
    var count: usize = 0;
    while (count < line.len and (line[count] == ' ' or line[count] == '\t' or line[count] == '\x0c')) count += 1;
    return count;
}

fn expectUnits(expected: []const u8, actual: []const u16) !void {
    const widened = try std.testing.allocator.alloc(u16, expected.len);
    defer std.testing.allocator.free(widened);
    for (expected, widened) |byte, *unit| unit.* = byte;
    try std.testing.expectEqualSlices(u16, widened, actual);
}

test "integer literals" {
    try std.testing.expectEqual(Integer{ .value = 42, .is_long = false, .is_decimal = true }, try parseInteger("42"));
    try std.testing.expectEqual(@as(u64, 1_000_000), (try parseInteger("1_000_000")).value);
    try std.testing.expectEqual(@as(u64, 0xCAFE), (try parseInteger("0xCAFE")).value);
    try std.testing.expectEqual(@as(u64, 0b101), (try parseInteger("0b101")).value);
    try std.testing.expectEqual(@as(u64, 0o17), (try parseInteger("017")).value);
    try std.testing.expectEqual(@as(u64, 0), (try parseInteger("0")).value);
    try std.testing.expect((try parseInteger("10L")).is_long);
    try std.testing.expectEqual(@as(u64, 1 << 31), (try parseInteger("2147483648")).value);
    try std.testing.expectEqual(@as(u64, 0xFFFFFFFF), (try parseInteger("0xFFFFFFFF")).value);
    try std.testing.expectError(error.OutOfRange, parseInteger("2147483649"));
    try std.testing.expectError(error.OutOfRange, parseInteger("0x1FFFFFFFF"));
    try std.testing.expectEqual(@as(u64, std.math.maxInt(u64)), (try parseInteger("0xFFFFFFFFFFFFFFFFL")).value);
    try std.testing.expectError(error.InvalidLiteral, parseInteger("09"));
    try std.testing.expectError(error.InvalidLiteral, parseInteger("1_"));
}

test "floating literals" {
    try std.testing.expectEqual(Floating{ .double = 1.5 }, try parseFloating("1.5"));
    try std.testing.expectEqual(Floating{ .float = 2.5 }, try parseFloating("2.5f"));
    try std.testing.expectEqual(Floating{ .double = 3.0 }, try parseFloating("3d"));
    try std.testing.expectEqual(Floating{ .double = 0.5 }, try parseFloating(".5"));
    try std.testing.expectEqual(Floating{ .double = 1.0 }, try parseFloating("1."));
    try std.testing.expectEqual(Floating{ .double = 1500 }, try parseFloating("1_500.0"));
    try std.testing.expectEqual(Floating{ .double = 12 }, try parseFloating("0x1.8p3"));
    try std.testing.expectEqual(Floating{ .float = 12 }, try parseFloating("0x1.8p3f"));
    try std.testing.expectEqual(Floating{ .double = 12 }, try parseFloating("0x1.8p3d"));
    try std.testing.expectEqual(Floating{ .double = 1e10 }, try parseFloating("1e10"));
}

test "char and string literals" {
    const gpa = std.testing.allocator;
    try std.testing.expectEqual(@as(u16, 'a'), try decodeChar(gpa, "'a'"));
    try std.testing.expectEqual(@as(u16, '\n'), try decodeChar(gpa, "'\\n'"));
    try std.testing.expectEqual(@as(u16, 0x41), try decodeChar(gpa, "'\\u0041'"));
    try std.testing.expectEqual(@as(u16, 0x41), try decodeChar(gpa, "'\\uu0041'"));
    try std.testing.expectEqual(@as(u16, 0), try decodeChar(gpa, "'\\0'"));
    try std.testing.expectEqual(@as(u16, 0o377), try decodeChar(gpa, "'\\377'"));
    try std.testing.expectEqual(@as(u16, 0xE9), try decodeChar(gpa, "'\xc3\xa9'"));

    const hello = try decodeString(gpa, "\"say \\\"hi\\\"\\t!\"");
    defer gpa.free(hello);
    try expectUnits("say \"hi\"\t!", hello);

    const emoji = try decodeString(gpa, "\"\xf0\x9f\x98\x80\"");
    defer gpa.free(emoji);
    try std.testing.expectEqualSlices(u16, &.{ 0xD83D, 0xDE00 }, emoji);

    try std.testing.expectError(error.InvalidLiteral, decodeString(gpa, "\"bad \\q\""));
}

test "text blocks strip incidental indentation" {
    const gpa = std.testing.allocator;
    const basic = try decodeTextBlock(gpa, "\"\"\"\n    hello\n      world\n    \"\"\"");
    defer gpa.free(basic);
    try expectUnits("hello\n  world\n", basic);

    const closing_inline = try decodeTextBlock(gpa, "\"\"\"\n    a\n    b\"\"\"");
    defer gpa.free(closing_inline);
    try expectUnits("a\nb", closing_inline);

    const closing_left = try decodeTextBlock(gpa, "\"\"\"\n    a   \n\n    b\n  \"\"\"");
    defer gpa.free(closing_left);
    try expectUnits("  a\n\n  b\n", closing_left);

    const escapes = try decodeTextBlock(gpa, "\"\"\"\n    one \\\n    two\\s\n    \"\"\"");
    defer gpa.free(escapes);
    try expectUnits("one two \n", escapes);

    const crlf = try decodeTextBlock(gpa, "\"\"\"\r\n  x\r\n  \"\"\"");
    defer gpa.free(crlf);
    try expectUnits("x\n", crlf);
}
