const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const precompile_module = b.createModule(.{
        .root_source_file = b.path("src/precompile.zig"),
        .target = b.graph.host,
        .optimize = .ReleaseSafe,
    });
    const nothing = b.addWriteFiles().add("nothing", "");
    precompile_module.addAnonymousImport("library.ast", .{ .root_source_file = nothing });
    precompile_module.addAnonymousImport("library.sig", .{ .root_source_file = nothing });
    precompile_module.addAnonymousImport("library.img", .{ .root_source_file = nothing });
    precompile_module.addAnonymousImport("library.reach", .{ .root_source_file = nothing });
    const precompile = b.addExecutable(.{ .name = "precompile", .root_module = precompile_module });
    const precompile_run = b.addRunArtifact(precompile);
    const library_ast = precompile_run.addOutputFileArg("library.ast");
    const library_sig = precompile_run.addOutputFileArg("library.sig");
    const library_img = precompile_run.addOutputFileArg("library.img");
    const library_reach = precompile_run.addOutputFileArg("library.reach");

    const javai = b.addModule("javai", .{
        .root_source_file = b.path("src/javai.zig"),
        .target = target,
        .optimize = optimize,
    });
    javai.addAnonymousImport("library.ast", .{ .root_source_file = library_ast });
    javai.addAnonymousImport("library.sig", .{ .root_source_file = library_sig });
    javai.addAnonymousImport("library.img", .{ .root_source_file = library_img });
    javai.addAnonymousImport("library.reach", .{ .root_source_file = library_reach });

    const exe = b.addExecutable(.{
        .name = "javai",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "javai", .module = javai },
            },
        }),
    });
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    b.step("run", "Run javai").dependOn(&run_cmd.step);

    const javai_tests = b.addRunArtifact(b.addTest(.{ .root_module = javai }));
    const exe_tests = b.addRunArtifact(b.addTest(.{ .root_module = exe.root_module }));
    const program_tests = b.addRunArtifact(b.addTest(.{
        .root_module = b.createModule(.{
            .root_source_file = b.path("tests/run_test.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "javai", .module = javai },
            },
        }),
    }));
    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&javai_tests.step);
    test_step.dependOn(&exe_tests.step);
    test_step.dependOn(&program_tests.step);
}
