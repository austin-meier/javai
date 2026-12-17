pub const syntax = @import("syntax.zig");
pub const check = @import("check.zig");
pub const vm = @import("vm.zig");
pub const run = @import("run.zig");

test {
    const testing = @import("std").testing;
    testing.refAllDecls(syntax);
    testing.refAllDecls(check);
    testing.refAllDecls(vm);
    testing.refAllDecls(run);
}
