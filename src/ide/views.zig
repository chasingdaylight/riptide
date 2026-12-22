//! The views of `riptide ui`: the files, the text editor, the designer, its
//! toolbox and its properties, and placeholders with sample contents until
//! their parts of RIPTIDE come.

const std = @import("std");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");
const designer_view = @import("designer_view.zig");
const files_view = @import("files_view.zig");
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
    .{ .name = "output", .title = "Output", .build = output },
    .{ .name = "watch", .title = "Watch", .build = watch },
};

const symbol_names = [_][]const u8{ "main", "WinMain", "wndProc", "onClick" };
const actions = [_][2][]const u8{
    .{ "Build", "Builds the hello example" },
    .{ "Run", "Runs the hello example" },
    .{ "Clear", "Clears the output" },
};

fn frameOf(ctx: Context) ?*Frame {
    const p = ctx.user orelse return null;
    return @ptrCast(@alignCast(p));
}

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

fn output(ctx: Context) core.Error!void {
    const s = ctx.ui;
    try begin(ctx);
    defer end(ctx);
    const f = frameOf(ctx) orelse return;
    _ = try s.setNext(.child_layout_axis, .x);
    _ = try s.setNext(.pref_height, s.em(3, 1));
    _ = try s.rowBegin();
    _ = try s.push(.pref_width, .textDim(20, 1));
    for (actions) |a| {
        _ = try s.spacer(s.em(0.5, 1));
        const sig = try widgets.button(s, a[0]);
        if (sig.clicked()) f.status = a[0];
        if (sig.hovering()) {
            try s.tooltipBegin();
            _ = try widgets.label(s, a[1]);
            try s.tooltipEnd();
        }
    }
    _ = s.pop(.pref_width);
    _ = s.rowEnd();
    _ = try s.setNext(.text_padding, s.top(.font_size));
    _ = try widgets.label(s, f.status);
}

fn watch(ctx: Context) core.Error!void {
    const s = ctx.ui;
    try begin(ctx);
    defer end(ctx);
    _ = try s.setNext(.text_padding, s.top(.font_size));
    _ = try s.setNextTag("weak");
    _ = try widgets.label(s, "No watches");
}
