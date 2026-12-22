//! The views of `riptide ui`: the files, the text editor, the designer, its
//! toolbox and its properties, the build's output, problems and tests,
//! what Find in Files found, the outline, the language servers' logs,
//! the project's git status and a file's diff, the debugger's call stack and registers, a terminal,
//! the user's settings, the project's theme, and placeholders until
//! their parts of RIPTIDE come.

const ui = @import("../ui/__root__.zig");
const designer_view = @import("designer_view.zig");
const stack_views = @import("debugger/stack_views.zig");
const files_view = @import("files_view.zig");
const git_diff_view = @import("git_diff_view.zig");
const git_view = @import("git_view.zig");
const find_view = @import("find_view.zig");
const output_view = @import("output_view.zig");
const problems_view = @import("problems_view.zig");
const properties_view = @import("properties_view.zig");
const server_log = @import("server_log.zig");
const symbols_view = @import("symbols_view.zig");
const tests_view = @import("tests_view.zig");
const text_settings = @import("text_settings.zig");
const terminal_view = @import("terminal_view.zig");
const text_view = @import("text_view.zig");
const toolbox_view = @import("toolbox_view.zig");
const user_settings_view = @import("user_settings_view.zig");

const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;
const Rule = ui.panels.View.Rule;

pub const rules = [_]Rule{
    .{ .name = "files", .title = "Files", .build = files_view.build },
    .{ .name = text_view.name, .title = "Text", .build = text_view.build, .tab_title = text_view.title, .settings = text_settings.settings },
    .{ .name = designer_view.name, .title = "Designer", .build = designer_view.build, .tab_title = designer_view.title },
    .{ .name = toolbox_view.name, .title = "Toolbox", .build = toolbox_view.build },
    .{ .name = properties_view.name, .title = "Properties", .build = properties_view.build },
    .{ .name = symbols_view.name, .title = "Symbols", .build = symbols_view.build },
    .{ .name = output_view.name, .title = "Output", .build = output_view.build },
    .{ .name = problems_view.name, .title = "Problems", .build = problems_view.build },
    .{ .name = find_view.name, .title = "Find Results", .build = find_view.build },
    .{ .name = tests_view.name, .title = "Tests", .build = tests_view.build },
    .{ .name = git_view.name, .title = "Git", .build = git_view.build },
    .{ .name = git_diff_view.name, .title = "Git Diff", .build = git_diff_view.build, .tab_title = git_diff_view.title },
    .{ .name = server_log.zig_name, .title = "Zig Server Log", .build = server_log.buildZig },
    .{ .name = server_log.c_name, .title = "C Server Log", .build = server_log.buildC },
    .{ .name = "watch", .title = "Watch", .build = watch },
    .{ .name = stack_views.call_stack_name, .title = "Call Stack", .build = stack_views.buildCallStack },
    .{ .name = stack_views.registers_name, .title = "Registers", .build = stack_views.buildRegisters },
    .{ .name = user_settings_view.name, .title = "User Settings", .build = user_settings_view.build },
    .{ .name = user_settings_view.project_name, .title = "Project Theme", .build = user_settings_view.buildProject },
    .{ .name = terminal_view.name, .title = "Terminal", .build = terminal_view.build },
};

/// A column of rows of text, an em high, below half an em.
fn begin(ctx: Context) core.Error!void {
    const s = ctx.ui;
    _ = try s.push(.pref_height, s.em(2.2, 1));
    _ = try s.spacer(s.em(0.5, 1));
}

fn end(ctx: Context) void {
    _ = ctx.ui.pop(.pref_height);
}

fn watch(ctx: Context) core.Error!void {
    const s = ctx.ui;
    try begin(ctx);
    defer end(ctx);
    _ = try s.setNext(.text_padding, s.top(.font_size));
    _ = try s.setNextTag("weak");
    _ = try widgets.label(s, "No watches");
}
