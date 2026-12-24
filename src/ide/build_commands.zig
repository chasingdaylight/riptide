//! The commands that build the project and run its program, stop the
//! build, choose its configuration (#288), show a C file's compile command
//! (`compile_command.zig`), go from one of its problems to the next or to a
//! place in a file, and clear its output; the Build menu; and taking the build's output
//! each frame. The build runs `zig build` on a thread of its own
//! (`project.Build`), after every file and form with changes is saved, as
//! Visual Studio saves them. `clear_output` and `find_code_location` are
//! the RAD Debugger's (`src/raddbg/raddbg.mdesk`, commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools), and the
//! bindings Visual Studio's.

const std = @import("std");
const compile_command = @import("compile_command.zig");
const problems = @import("problems.zig");
const ui = @import("../ui/__root__.zig");
const unsaved = @import("unsaved.zig");
const tests_view = @import("tests_view.zig");
const view_tabs = @import("view_tabs.zig");
const output_mod = @import("output.zig");
const output_view = @import("output_view.zig");
const palette_items = @import("palette_items.zig");
const project_mod = @import("../project/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Regs = ui.commands.Regs;
const Spec = ui.commands.Spec;

pub const Kind = enum { build, run_program, run_tests, run_selected_test, run_failed_tests, list_tests, stop_build, select_configuration, show_compile_command, next_problem, prev_problem, clear_output, find_code_location };

pub const specs = [_]Spec{
    .{ .name = "build", .display_name = "Build", .description = "Builds the project with its build's step.", .search_tags = "compile,make,zig" },
    .{ .name = "run_program", .display_name = "Run Program", .description = "Builds the project and runs its program with its build's run step.", .search_tags = "start,launch,execute" },
    .{ .name = "run_tests", .display_name = "Run Tests", .description = "Runs the build's test step and shows what it says of the tests in the Tests view.", .search_tags = "test,unit,check,zig build test" },
    .{ .name = "run_selected_test", .display_name = "Run Selected Test", .description = "Runs again the test selected in the Tests view, or every test of the binary selected; the other tests keep their results.", .search_tags = "test,unit,one,single,again" },
    .{ .name = "run_failed_tests", .display_name = "Run Failed Tests", .description = "Runs again the tests that failed in the last run, and those of binaries that were not built or could not be run; the other tests keep their results.", .search_tags = "test,unit,failed,again,rerun" },
    .{ .name = "list_tests", .display_name = "List Tests", .description = "Builds the binaries of the build's test step and lists their tests in the Tests view without running them.", .search_tags = "test,unit,list,discover" },
    .{ .name = "stop_build", .display_name = "Stop Build", .description = "Stops the build or the program that runs.", .search_tags = "cancel,kill,abort" },
    .{ .name = "select_configuration", .display_name = "Select Configuration", .description = "Makes one of the project's build configurations current: the options build and run_program pass to the build.", .search_tags = "configuration,debug,release,optimize,target,options,arguments" },
    .{ .name = "show_compile_command", .display_name = "Show Compile Command", .description = "Shows in the Output view the command compile_commands.json gives the C file shown, and the folder it runs in.", .search_tags = "compile,command,flags,clang,compile_commands" },
    .{ .name = "next_problem", .display_name = "Next Problem", .description = "Goes to the build's next error or warning.", .search_tags = "error,warning,diagnostic" },
    .{ .name = "prev_problem", .display_name = "Previous Problem", .description = "Goes to the build's previous error or warning.", .search_tags = "error,warning,diagnostic" },
    .{ .name = "clear_output", .display_name = "Clear Output", .description = "Clears all output." },
    .{ .name = "find_code_location", .display_name = "Find Code Location", .icon = .file_outline, .description = "Finds a specific source code location given file, line, and column coordinates. Opens the file if necessary.", .list_in_ui = false },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The Build menu's commands, and their letters.
pub const menu = [_][]const u8{ "build", "run_program", "run_tests", "run_selected_test", "run_failed_tests", "list_tests", "stop_build", "select_configuration", "show_compile_command", "", "next_problem", "prev_problem", "", "clear_output" };
pub const menu_codepoints = [_]u21{ 'b', 'r', 't', 'e', 'f', 'l', 's', 'o', 'm', 0, 'n', 'p', 0, 'c' };

comptime {
    std.debug.assert(menu.len == menu_codepoints.len);
}

/// Runs the command `kind` with its registers.
pub fn run(fr: *Frame, kind: Kind, regs: Regs, arena: Allocator) Allocator.Error!void {
    const string = regs.string;
    switch (kind) {
        .select_configuration => try selectConfiguration(fr, regs, arena),
        .show_compile_command => try compile_command.show(fr, regs.tab, arena),
        .build => try start(fr, .build, arena, null),
        .run_program => try start(fr, .run, arena, null),
        .run_tests => try start(fr, .@"test", arena, null),
        .run_selected_test => {
            const pick = tests_view.selectedPick(fr) orelse return fr.setStatus("No test is selected in the Tests view");
            try start(fr, .@"test", arena, &.{pick});
        },
        .run_failed_tests => {
            const p = &(fr.projects.current orelse return);
            const picks = try tests_view.failedPicks(arena, p.build.tests);
            if (picks.len == 0) return fr.setStatus("No test failed in the last run");
            try start(fr, .@"test", arena, picks);
        },
        .list_tests => try start(fr, .list_tests, arena, null),
        .stop_build => {
            const p = &(fr.projects.current orelse return);
            if (!p.build.running()) return fr.setStatus("Nothing is building");
            p.build.stop();
        },
        .next_problem, .prev_problem => try problems.step(fr, kind == .next_problem, arena),
        .clear_output => {
            const p = &(fr.projects.current orelse return);
            p.build.clear();
            try fr.output.clear(&p.build);
        },
        .find_code_location => try problems.findCodeLocation(fr, string, arena),
    }
}

/// Starts a run of the build of kind `kind`; of the tests `only` names
/// alone, when it names some (#341).
fn start(fr: *Frame, kind: project_mod.Build.Kind, arena: Allocator, only: ?[]const project_mod.TestRun.Pick) Allocator.Error!void {
    const io = fr.io orelse return;
    // the names are the last results', which a run going on lets go of
    const picks = if (only) |o| try dupePicks(arena, o) else null;
    if (!try unsaved.saveAll(fr, arena)) return;
    const p = try fr.projects.get(io);
    if (!p.hasBuild(io)) return fr.setStatus("Not built: the project's folder has no build.zig");
    const started = if (picks) |o| p.startTests(io, o, fr.projects.process_options) else p.startBuild(io, kind, fr.projects.process_options);
    started catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return fr.setStatus("Not built: no thread could be started for it"),
    };
    switch (kind) {
        .build => fr.setStatus("Building"),
        .run => fr.setStatus("Running"),
        .@"test", .list_tests => {
            fr.setStatus(if (kind == .list_tests) "Listing the tests" else if (picks == null) "Running the tests" else "Running the tests again");
            _ = try view_tabs.show(fr, tests_view.name);
            return;
        },
    }
    showOutput(fr);
}

fn dupePicks(arena: Allocator, picks: []const project_mod.TestRun.Pick) Allocator.Error![]const project_mod.TestRun.Pick {
    const out = try arena.alloc(project_mod.TestRun.Pick, picks.len);
    for (picks, out) |p, *d| d.* = .{ .binary = try arena.dupe(u8, p.binary), .name = try arena.dupe(u8, p.name) };
    return out;
}

/// Selects an Output tab in its panel, as Visual Studio shows its output
/// when a build starts; the focus stays where it is.
pub fn showOutput(fr: *Frame) void {
    var it: ?*ui.panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (!std.mem.eql(u8, t.view, output_view.name)) continue;
        fr.tree.focusTab(p, t);
        return;
    };
}

/// Takes what the build wrote since the last frame into the output, and
/// says in the status bar how it ended when it does.
pub fn poll(fr: *Frame) Allocator.Error!void {
    const p = &(fr.projects.current orelse return);
    const was_running = p.build.running();
    _ = try p.build.poll();
    _ = try fr.output.sync(fr.output.buf.gpa, &p.build);
    if (!was_running or p.build.running()) return;
    // it may have written files, its compile commands among them
    p.markStale();
    const e = p.build.end orelse return;
    const how = try output_mod.endLine(fr.output.buf.gpa, e, p.build.argv);
    defer fr.output.buf.gpa.free(how);
    fr.setStatus(how);
    if (p.build.tests_ended != fr.tests.seen) {
        fr.tests.seen = p.build.tests_ended;
        try fr.tests.take(p.build.tests);
        var a: std.heap.ArenaAllocator = .init(fr.output.buf.gpa);
        defer a.deinit();
        const counts = try project_mod.test_results.line(a.allocator(), p.build.tests.counts());
        fr.setStatus(try a.allocator().print("Tests: {s}", .{counts}));
    }
}

/// Makes the configuration `regs.string` names current and writes it to
/// the project's settings; without one, lists them.
fn selectConfiguration(fr: *Frame, regs: Regs, arena: Allocator) Allocator.Error!void {
    const io = fr.io orelse return;
    const p = try fr.projects.get(io);
    const s = &p.settings;
    if (s.configurations.len == 0) return fr.setStatus("The project has no build configurations: Project Settings adds them");
    if (regs.string.len == 0) {
        fr.lister.openItems(palette_items.configurations, regs.ui_key);
        fr.panel_frame.menu_bar.leave();
        return;
    }
    for (s.configurations) |c| if (std.mem.eql(u8, c.name, regs.string)) {
        try s.select(c.name);
        p.saveSettings(io) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CannotWrite => return fr.setStatus("The configuration is current, but the project's settings file could not be written"),
        };
        return fr.setStatus(try arena.print("Configuration: {s}", .{c.name}));
    };
    fr.setStatus(try arena.print("The project has no build configuration named {s}", .{regs.string}));
}
