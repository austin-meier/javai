pub const File = struct {
    path: []const u8,
    source: []const u8,
};

pub const files = [_]File{
    .{ .path = "javai:java/lang", .source = @embedFile("lib/java/lang.java") },
    .{ .path = "javai:java/io", .source = @embedFile("lib/java/io.java") },
    .{ .path = "javai:java/util", .source = @embedFile("lib/java/util.java") },
    .{ .path = "javai:java/util/function", .source = @embedFile("lib/java/util/function.java") },
};
