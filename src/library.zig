pub const File = struct {
    path: []const u8,
    source: []const u8,
};

pub const files = [_]File{
    .{ .path = "javai:java/lang", .source = @embedFile("lib/java_lang.java") },
};
