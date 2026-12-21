//! The views of `riptide ui`, each a placeholder with sample contents
//! until its part of RIPTIDE comes (the editor, #28; the designer, #30).

const std = @import("std");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;
const Rule = ui.panels.View.Rule;

pub const rules = [_]Rule{
    .{ .name = "files", .title = "Files", .build = files },
    .{ .name = "symbols", .title = "Symbols", .build = symbols },
    .{ .name = "hello_zig", .title = "hello.zig", .build = helloZig },
    .{ .name = "hello_c", .title = "hello.c", .build = helloC },
    .{ .name = "output", .title = "Output", .build = output },
    .{ .name = "watch", .title = "Watch", .build = watch },
};

const file_names = [_][]const u8{ "hello.zig", "hello.c", "hello.form.zig", "build.zig" };
const symbol_names = [_][]const u8{ "main", "WinMain", "wndProc", "onClick" };
const actions = [_][2][]const u8{
    .{ "Build", "Builds the hello example" },
    .{ "Run", "Runs the hello example" },
    .{ "Clear", "Clears the output" },
};
const c_lines = [_][]const u8{
    "#include <windows.h>",
    "",
    "int main(void) {",
    "    return 0;",
    "}",
};
const zig_lines = [_][]const u8{
    "const std = @import(\"std\");",
    "",
    "pub fn main() void {",
    "    std.debug.print(\"hello\\n\", .{});",
    "}",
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

/// The files; the one clicked last is shown selected, by tab.
fn files(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const state = try ctx.state(struct { selected: usize = 0 });
    try begin(ctx);
    defer end(ctx);
    for (file_names, 0..) |name, i| {
        _ = try s.setNext(.text_padding, s.top(.font_size));
        if (i == state.selected) _ = try s.setNextTag("pop");
        const box = try s.buildBoxFromPrint(flag.draw_text | flag.clickable | flag.draw_hot_effects |
            (if (i == state.selected) flag.draw_background else 0), "{s}##file_{d}", .{ name, ctx.tab.id });
        if (s.signalFromBox(box).pressed()) state.selected = i;
    }
}

fn symbols(ctx: Context) core.Error!void {
    try lines(ctx, &symbol_names, false);
}

fn helloZig(ctx: Context) core.Error!void {
    try lines(ctx, &zig_lines, true);
}

fn helloC(ctx: Context) core.Error!void {
    try lines(ctx, &c_lines, true);
}

fn lines(ctx: Context, text: []const []const u8, code: bool) core.Error!void {
    const s = ctx.ui;
    try begin(ctx);
    defer end(ctx);
    const f = frameOf(ctx);
    if (code) if (f) |fr| {
        _ = try s.push(.font, fr.fonts.code);
    };
    defer if (code) if (f != null) {
        _ = s.pop(.font);
    };
    for (text) |line| {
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
