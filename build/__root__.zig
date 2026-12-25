const std = @import("std");

pub const zon = @import("../build.zig.zon");
pub const rstd = @import("rstd");
const CompileCommands = @import("compile_commands.zig");
const debuggees = @import("debuggees.zig");
const examples = @import("examples.zig");
const fallback_fonts = @import("fallback_fonts.zig");
const hot_reload = @import("hot_reload.zig");
const icon_font = @import("icon_font.zig");
const standard_tests = @import("standard_tests.zig");
const tree_sitter = @import("tree_sitter.zig");
const zydis = @import("zydis.zig");

const rstdbuild = rstd.buildutils;

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // rstd (vendor/rstd): rgl draws the interface, on Vulkan where it can
    // (#494), which brings vulkan-zig and Vulkan-Headers, pinned by rstd's
    // hashes (approved by emanspeaks, 2026-12-23); libghostty-vt for the
    // terminal (rstd.vt, #499)
    const rstd_mod = try rstdbuild.addRstd(b, target, null, true, .{ .optimize = optimize, .blas_cores = .none, .vt = true });

    // every C file the build compiles is added to it, for clangd
    const commands: CompileCommands = .init(b);

    // reads forms (src/code) and the editor's files (src/syntax), with the grammars' queries
    // and disassembles the debuggees' code (src/debug/disasm)
    // and draws its icons with a font it makes from chasingdaylight/fonts (src/ui/icons),
    // and what the user's fonts lack with two of its fonts (src/ide/fallback_fonts.zig)
    const imports: Imports = .{ .rstd = rstd_mod, .tree_sitter = tree_sitter.module(b, target, optimize, commands), .queries = tree_sitter.queriesModule(b), .zydis = zydis.module(b, target, optimize, commands), .icon_font = try icon_font.module(b), .fallback_fonts = fallback_fonts.module(b) };

    // a host and the interface as a DLL, for work on RIPTIDE itself (#785)
    const hot = hot_reload.enabled(b);
    if (hot) {
        const vt = rstd_mod.mod.import_table.get("rstd_ghostty") orelse @panic("rstd has no module of libghostty-vt");
        hot_reload.moveLibraries(b, target, optimize, &.{ imports.tree_sitter, imports.zydis, vt });
        hot_reload.addInterface(b, module(b, "src/__interface__.zig", target, optimize, imports, commonOptions(b, hot)));
    }

    const mod = module(b, "src/__root__.zig", target, optimize, imports, commonOptions(b, hot));
    const exe = b.addExecutable(.{ .name = "riptide", .root_module = mod, .win32_manifest = b.path("src/riptide.manifest") });
    b.installArtifact(exe);
    // Microsoft's console host, in the folder `conpty` beside the program, for
    // `terminal_host: packaged` (rstd.pty, #522); without it that is Windows' own
    const with_conpty = b.option(bool, "conpty", "Fetch Microsoft's newer console host and install it beside riptide.exe (default: on)") orelse true;
    if (with_conpty) if (rstd_mod.dep) |dep| rstd.buildroot.conpty.install(b, dep.builder, target);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    b.step("run", "Run riptide").dependOn(&run_cmd.step);

    // a language server for the tests of the LSP client
    const fake_mod = b.createModule(.{ .root_source_file = b.path("src/lsp/_test/fake_server.zig"), .target = target, .optimize = optimize });
    rstd_mod.addImportToModule(fake_mod);
    const fake_lsp = b.addExecutable(.{ .name = "fake-lsp", .root_module = fake_mod });
    const test_options = commonOptions(b, false);
    test_options.addOptionPath("fake_lsp_exe", fake_lsp.getEmittedBin());
    // a shell for the tests of the terminal on rstd's console server
    const shell_mod = b.createModule(.{ .root_source_file = b.path("src/ide/terminal/_test/shell.zig"), .target = target, .optimize = optimize });
    rstd_mod.addImportToModule(shell_mod);
    const test_shell = b.addExecutable(.{ .name = "test-shell", .root_module = shell_mod });
    test_options.addOptionPath("test_shell_exe", test_shell.getEmittedBin());
    // an agent of the Agent Client Protocol for the tests of the Agent tabs
    const fake_acp_mod = b.createModule(.{ .root_source_file = b.path("src/ide/agents/acp/_test/fake_agent.zig"), .target = target, .optimize = optimize });
    rstd_mod.addImportToModule(fake_acp_mod);
    const fake_acp = b.addExecutable(.{ .name = "fake-acp", .root_module = fake_acp_mod });
    test_options.addOptionPath("fake_acp_exe", fake_acp.getEmittedBin());
    // a debug adapter for the tests of the Debug Adapter Protocol's client
    const fake_dap_mod = b.createModule(.{ .root_source_file = b.path("src/debug/dap/_test/fake_adapter.zig"), .target = target, .optimize = optimize });
    rstd_mod.addImportToModule(fake_dap_mod);
    const fake_dap = b.addExecutable(.{ .name = "fake-lldb-dap", .root_module = fake_dap_mod });
    test_options.addOptionPath("fake_dap_exe", fake_dap.getEmittedBin());

    // `riptide rdi` alone, the converter the debug-info cache's tests start
    const rdi_command_mod = b.createModule(.{ .root_source_file = b.path("src/debug/rdi_command.zig"), .target = target, .optimize = optimize });
    rstd_mod.addImportToModule(rdi_command_mod);
    const converter_mod = b.createModule(.{ .root_source_file = b.path("src/debug/_test/converter.zig"), .target = target, .optimize = optimize });
    converter_mod.addImport("rdi_command", rdi_command_mod);
    const converter = b.addExecutable(.{ .name = "test-converter", .root_module = converter_mod });
    test_options.addOptionPath("converter_exe", converter.getEmittedBin());
    // `riptide dap` alone, the adapter on Windows's Debugger Engine
    const dap_command_mod = b.createModule(.{ .root_source_file = b.path("src/commands/dap.zig"), .target = target, .optimize = optimize });
    rstd_mod.addImportToModule(dap_command_mod);
    const own_dap_mod = b.createModule(.{ .root_source_file = b.path("src/debug/dap/_test/own_adapter.zig"), .target = target, .optimize = optimize });
    own_dap_mod.addImport("dap_command", dap_command_mod);
    const own_dap = b.addExecutable(.{ .name = "own-dap", .root_module = own_dap_mod });
    test_options.addOptionPath("own_dap_exe", own_dap.getEmittedBin());
    debuggees.add(b, test_options, commands);

    const test_mod = module(b, "src/__root__.zig", target, optimize, imports, test_options);
    // the examples' files the tests of forms read (`src/code/_test/common.zig`)
    for ([_][]const u8{ "clear.form.c", "clear.form.h", "clear.form.zig", "hello.form.c", "hello.form.h", "hello.form.zig", "resources.rc" }) |name| {
        const path = b.fmt("examples/hello/{s}", .{name});
        test_mod.addAnonymousImport(path, .{ .root_source_file = b.path(path) });
    }
    // the C and Zig programs whose PDBs the tests of `riptide rdi` convert (never run)
    if (rstd_mod.dep) |dep| test_mod.addImport("rstd_test_bins", try rstd.buildroot.testbins.module(dep.builder));
    const filters = b.option([]const []const u8, "test-filter", "Run only the tests whose names hold this") orelse &.{};
    const tests = b.addTest(.{ .name = "riptide-test", .root_module = test_mod, .filters = filters });
    const run_tests = b.addRunArtifact(tests);
    // the tests read what is no input of the step, and time what they start
    run_tests.has_side_effects = true;
    const test_step = b.step("test", "Run riptide's unit tests and the standard files' tests");
    test_step.dependOn(&run_tests.step);
    standard_tests.add(b, test_step, target, optimize, rstd_mod, commands);

    // the window's frames timed off screen (`src/ide/_test/frame_bench.zig`)
    const bench = b.addTest(.{ .name = "riptide-bench", .root_module = test_mod, .filters = &.{"frame bench"} });
    const run_bench = b.addRunArtifact(bench);
    run_bench.has_side_effects = true;
    run_bench.setEnvironmentVariable("RIPTIDE_BENCH", "1");
    if (b.option(u32, "bench-frames", "Frames a scene of the bench draws")) |n| run_bench.setEnvironmentVariable("RIPTIDE_BENCH_FRAMES", b.fmt("{d}", .{n}));
    b.step("bench", "Time the window's frames on the software surface and the GPU into .zig-cache/tmp/frame-bench*.txt (with -Doptimize=fast)").dependOn(&run_bench.step);

    try examples.add(b, optimize, commands);
}

/// The options the program and its tests both have; `hot` where the
/// interface is a DLL.
fn commonOptions(b: *std.Build, hot: bool) *std.Build.Step.Options {
    const options = b.addOptions();
    options.addOption(bool, "hot_reload", hot);
    options.addOption([]const u8, "version", zon.version);
    // for the bench, which opens an example's form
    options.addOptionPathUntracked("examples_dir", b.path("examples"));
    // for the tests that run a build, as there may be no Zig on PATH
    options.addOption([]const u8, "zig_exe", b.graph.zig_exe);
    return options;
}

/// What RIPTIDE's module imports besides its options.
const Imports = struct { rstd: rstdbuild.DepModule, tree_sitter: *std.Build.Module, queries: *std.Build.Module, zydis: *std.Build.Module, icon_font: *std.Build.Module, fallback_fonts: *std.Build.Module };

/// RIPTIDE's module of `root`, with `options` as its `build_options`.
fn module(b: *std.Build, root: []const u8, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, imports: Imports, options: *std.Build.Step.Options) *std.Build.Module {
    const mod = b.createModule(.{
        .root_source_file = b.path(root),
        .target = target,
        .optimize = optimize,
    });
    mod.addOptions("build_options", options);
    imports.rstd.addImportToModule(mod);
    mod.addImport("tree_sitter", imports.tree_sitter);
    mod.addImport("tree_sitter_queries", imports.queries);
    mod.addImport("zydis", imports.zydis);
    mod.addImport("icon_font", imports.icon_font);
    mod.addImport("fallback_fonts", imports.fallback_fonts);
    return mod;
}
