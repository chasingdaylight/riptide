//! Tests: a tab's settings, opened by the gear button of the focused
//! panel's selected tab, in a window of 400 by 300: the tab's font size,
//! which every view's tab has, then its view's own rows.

const std = @import("std");
const core = @import("../../core/__root__.zig");
const widgets = @import("../../widgets/__root__.zig");
const frame_test = @import("frame.zig");
const harness = @import("../../core/_test/harness.zig");
const View = @import("../View.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

/// A tab's one state: what its settings' rows and its view saw.
const Seen = struct { builds: u32 = 0, rect: core.Bounds = .{}, font_size: f32 = 0 };

fn view(ctx: View.Context) core.Error!void {
    (try ctx.state(Seen)).font_size = ctx.ui.top(.font_size);
    _ = try widgets.label(ctx.ui, ctx.tab.view);
}

fn settings(ctx: View.Context) core.Error!void {
    const seen = try ctx.state(Seen);
    seen.builds += 1;
    seen.rect = ctx.rect;
    _ = try widgets.label(ctx.ui, "Some Setting");
}

/// a and c have settings of their own, b only the font size.
const rules = [_]View.Rule{
    .{ .name = "a", .title = "Alpha", .build = view, .settings = .{ .rows = 2, .build = settings } },
    .{ .name = "b", .title = "Beta", .build = view },
    .{ .name = "c", .title = "Gamma", .build = view, .settings = .{ .rows = 2, .build = settings } },
};

const gear = "\u{2026}###edit_view_{d}";

/// A frame built with the settings' floating view first; the commands it
/// asks for run.
fn step(f: *Fixture) !void {
    const ui = try f.h.begin();
    _ = try ui.push(.font, f.main);
    _ = try ui.push(.font_size, 11);
    const content: core.Bounds = .{ .min = .{ .x = 2, .y = 40 }, .max = .{ .x = 398, .y = 270 } };
    _ = try f.frame.buildTabSettings(ui, content, .{ .max = .{ .x = 400, .y = 300 } });
    try f.frame.build(ui, content);
    try f.h.end();
    try f.frame.applyCommands();
}

fn press(f: *Fixture, p: core.PointF32) !void {
    try f.h.moveMouse(p.x, p.y);
    try step(f);
    try f.h.press(.left);
    try step(f);
    try f.h.release(.left);
    try step(f);
}

fn init(f: *Fixture) !void {
    try f.init();
    f.frame.rules = &rules;
    for (0..6) |_| try step(f);
}

test "tab settings: the gear is on the focused panel's selected tab" {
    var f: Fixture = undefined;
    try init(&f);
    defer f.deinit();
    const a = f.left.tabs.items[0];
    const b = f.left.tabs.items[1];
    const c = f.right.tabs.items[0];
    _ = try f.box(gear, .{a.id});
    // c's panel is not focused
    try testing.expectError(error.TestUnexpectedResult, f.box(gear, .{c.id}));
    f.tree.focusTab(f.left, b);
    for (0..2) |_| try step(&f);
    _ = try f.box(gear, .{b.id});
    try testing.expectError(error.TestUnexpectedResult, f.box(gear, .{a.id}));
}

test "tab settings: the gear opens them, and a press outside or again closes them" {
    var f: Fixture = undefined;
    try init(&f);
    defer f.deinit();
    const a = f.left.tabs.items[0];
    const at = (try f.box(gear, .{a.id})).rect.center();
    try press(&f, at);
    try testing.expect(f.frame.tab_settings.open);
    try testing.expectEqual(a.id, f.frame.tab_settings.tab);
    for (0..2) |_| try step(&f);
    const seen = try f.frame.states.get(Seen, a.id);
    try testing.expect(seen.builds > 0);
    // two rows of 2.4 ems, below the title and the font size
    try testing.expectApproxEqAbs(@floor(11 * View.settings_row_ems) * 2, seen.rect.size().y, 0.01);
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    try testing.expect(harness.findString(root, "Alpha Settings") != null);
    try testing.expect(harness.findString(root, "Tab Font Size") != null);
    // the gear pressed again closes them, and leaves them closed
    try press(&f, at);
    try testing.expect(!f.frame.tab_settings.open);
    // opened from the Tab menu's command, and closed by a press elsewhere
    try f.frame.push(.tab_settings, .{});
    try f.frame.applyCommands();
    try testing.expect(f.frame.tab_settings.open);
    try press(&f, .{ .x = 5, .y = 290 });
    try testing.expect(!f.frame.tab_settings.open);
}

test "tab settings: a view with none of its own has the font size, and they close with their tab" {
    var f: Fixture = undefined;
    try init(&f);
    defer f.deinit();
    const a = f.left.tabs.items[0];
    const b = f.left.tabs.items[1];
    try f.frame.push(.tab_settings, .{ .tab = b.id });
    try f.frame.applyCommands();
    try testing.expect(f.frame.tab_settings.open);
    for (0..2) |_| try step(&f);
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    try testing.expect(harness.findString(root, "Beta Settings") != null);
    try testing.expect(harness.findString(root, "Tab Font Size") != null);
    try f.h.push(.{ .kind = .press, .slot = .cancel, .key = .esc });
    try step(&f);
    try testing.expect(!f.frame.tab_settings.open);
    try f.frame.push(.tab_settings, .{ .tab = a.id });
    try f.frame.push(.close_tab, .{ .tab = a.id });
    try f.frame.applyCommands();
    try step(&f);
    try testing.expect(!f.frame.tab_settings.open);
}

test "tab settings: a tab's view is built at its font size" {
    var f: Fixture = undefined;
    try init(&f);
    defer f.deinit();
    const a = f.left.tabs.items[0];
    try testing.expectEqual(@as(f32, 11), (try f.frame.states.get(Seen, a.id)).font_size);
    try View.setFontSize(&f.tree, a, 99);
    try testing.expectEqualStrings("72", a.setting(View.font_size_setting) orelse return error.TestUnexpectedResult);
    try View.setFontSize(&f.tree, a, 15.4);
    try step(&f);
    try testing.expectEqual(@as(f32, 15), (try f.frame.states.get(Seen, a.id)).font_size);
}
