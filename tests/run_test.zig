const std = @import("std");
const javai = @import("javai");

const programs = [_][]const u8{ "Hello", "Arithmetic", "Strings", "Control", "Objects", "Arrays", "Exceptions", "Switches", "EnumsRecords", "Garbage" };

const Run = struct {
    exit_code: u8,
    out: []const u8,
    err: []const u8,
};

fn runProgram(arena: std.mem.Allocator, path: []const u8, source: []const u8) !Run {
    var out: std.Io.Writer.Allocating = .init(arena);
    var err: std.Io.Writer.Allocating = .init(arena);
    const exit_code = try javai.run.runSource(std.testing.allocator, std.testing.io, path, source, .{ .out = &out.writer, .err = &err.writer });
    return .{ .exit_code = exit_code, .out = out.written(), .err = err.written() };
}

test "programs print exactly what the JDK prints" {
    inline for (programs) |name| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const result = try runProgram(arena.allocator(), name ++ ".java", @embedFile("programs/" ++ name ++ ".java"));
        if (result.err.len > 0) std.debug.print("{s}: {s}\n", .{ name, result.err });
        try std.testing.expectEqual(@as(u8, 0), result.exit_code);
        try std.testing.expectEqualStrings(@embedFile("programs/" ++ name ++ ".out"), result.out);
    }
}

test "uncaught exceptions print a stack trace and exit with 1" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Divide.java",
        \\class Divide {
        \\    static int divide(int a, int b) { return a / b; }
        \\    public static void main(String[] args) {
        \\        System.out.println("before");
        \\        System.out.println(divide(1, 0));
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings("before\n", result.out);
    try std.testing.expectEqualStrings(
        "Exception in thread \"main\" java.lang.ArithmeticException: / by zero\n" ++
            "\tat Divide.divide(Divide.java)\n" ++
            "\tat Divide.main(Divide.java)\n",
        result.err,
    );
}

test "type errors are reported with locations" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Bad.java",
        \\class Bad {
        \\    public static void main(String[] args) {
        \\        int x = "nope";
        \\        byte b = 200;
        \\        undefined(1);
        \\        boolean flag = 1;
        \\    }
        \\}
    );
    try std.testing.expectEqual(@as(u8, 1), result.exit_code);
    try std.testing.expectEqualStrings(
        \\Bad.java:3:17: error: incompatible types: String cannot be converted to int
        \\Bad.java:4:18: error: incompatible types: possible lossy conversion from int to byte
        \\Bad.java:5:9: error: no suitable method found for undefined(int)
        \\Bad.java:6:24: error: incompatible types: possible lossy conversion from int to boolean
        \\
    , result.err);
}

test "compact source files run without a class declaration" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const result = try runProgram(arena.allocator(), "Script.java",
        \\int twice(int x) { return x * 2; }
        \\
        \\void main() {
        \\    System.out.println("twice 21 = " + twice(21));
        \\}
    );
    try std.testing.expectEqualStrings("", result.err);
    try std.testing.expectEqualStrings("twice 21 = 42\n", result.out);
}
