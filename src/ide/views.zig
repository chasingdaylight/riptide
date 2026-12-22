//! The views of `riptide ui`: the files, the text editor, the designer, its
//! toolbox and its properties, the build's output and problems, and
//! placeholders with sample contents until their parts of RIPTIDE come.

const ui = @import("../ui/__root__.zig");
const designer_view = @import("designer_view.zig");
const files_view = @import("files_view.zig");
const output_view = @import("output_view.zig");
const problems_view = @import("problems_view.zig");
const properties_view = @import("properties_view.zig");
const text_view = @import("text_view.zig");
const toolbox_view = @import("toolbox_view.zig");

const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;
const Rule = ui.panels.View.Rule;

pub const rules = [_]Rule{
    .{ .name = "files", .title = "Files", .build = files_view.build },
    .{ .name = text_view.name, .title = "Text", .build = text_view.build, .tab_title = text_view.title },
    .{ .name = designer_view.name, .title = "Designer", .build = designer_view.build, .tab_title = designer_view.title },
    .{ .name = toolbox_view.name, .title = "Toolbox", .build = toolbox_view.build },
    .{ .name = properties_view.name, .title = "Properties", .build = properties_view.build },
    .{ .name = "symbols", .title = "Symbols", .build = symbols },
    .{ .name = output_view.name, .title = "Output", .build = output_view.build },
    .{ .name = problems_view.name, .title = "Problems", .build = problems_view.build },
    .{ .name = "watch", .title = "Watch", .build = watch },
};

const symbol_names = [_][]const u8{ "main", "WinMain", "wndProc", "onClick" };

/// A column of rows of text, an em high, below half an em.
fn begin(ctx: Context) core.Error!void {
    const s = ctx.ui;
    _ = try s.push(.pref_height, s.em(2.2, 1));
    _ = try s.spacer(s.em(0.5, 1));
}

fn end(ctx: Context) void {
    _ = ctx.ui.pop(.pref_height);
}

fn symbols(ctx: Context) core.Error!void {
    const s = ctx.ui;
    try begin(ctx);
    defer end(ctx);
    for (symbol_names) |line| {
        _ = try s.setNext(.text_padding, s.top(.font_size));
        _ = try widgets.label(s, line);
    }
}

fn watch(ctx: Context) core.Error!void {
    const s = ctx.ui;
    try begin(ctx);
    defer end(ctx);
    _ = try s.setNext(.text_padding, s.top(.font_size));
    _ = try s.setNextTag("weak");
    _ = try widgets.label(s, "No watches");
}
