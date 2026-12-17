const std = @import("std");

pub fn floating(buffer: []u8, value: anytype) []const u8 {
    if (std.math.isNan(value)) return "NaN";
    if (std.math.isInf(value)) return if (value > 0) "Infinity" else "-Infinity";
    if (value == 0) return if (std.math.signbit(value)) "-0.0" else "0.0";

    var scientific: [64]u8 = undefined;
    var digits_buffer: [32]u8 = undefined;
    const shortest = splitScientific(std.fmt.bufPrint(&scientific, "{e}", .{@abs(value)}) catch unreachable, &digits_buffer);
    const decimal = if (shortest.digits.len > 1) shortest else closestTwoDigits(@abs(value), shortest.exponent, &digits_buffer);
    const digits = if (decimal.digits.len == 0) "0" else decimal.digits;
    const exponent = decimal.exponent;

    var out: std.ArrayList(u8) = .initBuffer(buffer);
    if (value < 0) out.appendAssumeCapacity('-');
    const magnitude = @abs(value);
    if (magnitude >= 1e-3 and magnitude < 1e7) {
        const point: i32 = exponent + 1;
        if (point <= 0) {
            out.appendSliceAssumeCapacity("0.");
            out.appendNTimesAssumeCapacity('0', @intCast(-point));
            out.appendSliceAssumeCapacity(digits);
        } else if (point >= digits.len) {
            out.appendSliceAssumeCapacity(digits);
            out.appendNTimesAssumeCapacity('0', @intCast(point - @as(i32, @intCast(digits.len))));
            out.appendSliceAssumeCapacity(".0");
        } else {
            const split: usize = @intCast(point);
            out.appendSliceAssumeCapacity(digits[0..split]);
            out.appendAssumeCapacity('.');
            out.appendSliceAssumeCapacity(digits[split..]);
        }
    } else {
        out.appendAssumeCapacity(digits[0]);
        out.appendAssumeCapacity('.');
        out.appendSliceAssumeCapacity(if (digits.len > 1) digits[1..] else "0");
        out.appendAssumeCapacity('E');
        out.printAssumeCapacity("{d}", .{exponent});
    }
    return out.items;
}

const Scientific = struct {
    digits: []const u8,
    exponent: i32,
};

fn closestTwoDigits(magnitude: anytype, shortest_exponent: i32, digits_buffer: []u8) Scientific {
    const exact: f128 = magnitude;
    const exponent = if (divPow10(exact, shortest_exponent) < 1) shortest_exponent - 1 else shortest_exponent;
    const rounded: u32 = @intFromFloat(@round(divPow10(exact, exponent - 1)));
    const carried = rounded >= 100;
    const two_digits = if (carried) rounded / 10 else rounded;
    digits_buffer[0] = '0' + @as(u8, @intCast(two_digits / 10));
    digits_buffer[1] = '0' + @as(u8, @intCast(two_digits % 10));
    return .{
        .digits = std.mem.trimEnd(u8, digits_buffer[0..2], "0"),
        .exponent = if (carried) exponent + 1 else exponent,
    };
}

fn divPow10(value: f128, power: i32) f128 {
    var scale: f128 = 1;
    for (0..@abs(power)) |_| scale *= 10;
    return if (power >= 0) value / scale else value * scale;
}

fn splitScientific(rendered: []const u8, digits_buffer: []u8) Scientific {
    const e_index = std.mem.indexOfScalar(u8, rendered, 'e').?;
    var count: usize = 0;
    for (rendered[0..e_index]) |c| {
        if (c == '.') continue;
        digits_buffer[count] = c;
        count += 1;
    }
    return .{
        .digits = digits_buffer[0..count],
        .exponent = std.fmt.parseInt(i32, rendered[e_index + 1 ..], 10) catch unreachable,
    };
}

fn expectFormat(expected: []const u8, value: anytype) !void {
    var buffer: [64]u8 = undefined;
    try std.testing.expectEqualStrings(expected, floating(&buffer, value));
}

test "doubles format like Double.toString" {
    try expectFormat("1.0", @as(f64, 1.0));
    try expectFormat("0.1", @as(f64, 0.1));
    try expectFormat("100.0", @as(f64, 100.0));
    try expectFormat("3.14159", @as(f64, 3.14159));
    try expectFormat("0.001", @as(f64, 0.001));
    try expectFormat("1.0E-4", @as(f64, 0.0001));
    try expectFormat("1234567.0", @as(f64, 1234567.0));
    try expectFormat("1.0E7", @as(f64, 1e7));
    try expectFormat("1.23456789E8", @as(f64, 123456789.0));
    try expectFormat("-2.5", @as(f64, -2.5));
    try expectFormat("-0.0", @as(f64, -0.0));
    try expectFormat("NaN", std.math.nan(f64));
    try expectFormat("-Infinity", -std.math.inf(f64));
    try expectFormat("0.30000000000000004", @as(f64, 0.1) + @as(f64, 0.2));
    try expectFormat("1.7976931348623157E308", std.math.floatMax(f64));
    try expectFormat("4.9E-324", std.math.floatTrueMin(f64));
    try expectFormat("2.0", @as(f64, 2.0));
    try expectFormat("2.0E-5", @as(f64, 2e-5));
    try expectFormat("9.9E-324", @as(f64, 1e-323));
    try expectFormat("1.0E23", @as(f64, 1e23));
    try expectFormat("2.0E22", @as(f64, 2e22));
}

test "floats format like Float.toString" {
    try expectFormat("0.1", @as(f32, 0.1));
    try expectFormat("3.4028235E38", std.math.floatMax(f32));
    try expectFormat("1.4E-45", std.math.floatTrueMin(f32));
    try expectFormat("0.3", @as(f32, 0.1) + @as(f32, 0.2));
}
