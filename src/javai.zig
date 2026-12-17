pub const syntax = @import("syntax.zig");
pub const check = @import("check.zig");
pub const vm = @import("vm.zig");
pub const run = @import("run.zig");
pub const sources = @import("sources.zig");
pub const project = @import("project.zig");
pub const tests = @import("tests.zig");
pub const git = @import("git.zig");
pub const dependencies = @import("dependencies.zig");

test {
    const testing = @import("std").testing;
    testing.refAllDecls(syntax);
    testing.refAllDecls(check);
    testing.refAllDecls(vm);
    testing.refAllDecls(run);
    testing.refAllDecls(sources);
    testing.refAllDecls(project);
    testing.refAllDecls(tests);
    testing.refAllDecls(git);
    testing.refAllDecls(dependencies);
}
