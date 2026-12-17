pub const syntax = @import("syntax.zig");

test {
    @import("std").testing.refAllDecls(syntax);
}
