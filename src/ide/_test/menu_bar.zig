//! Tests: Alt focuses the menu bar, which underlines the menus' letters;
//! a letter, or Alt with it, opens a menu, the arrows go to the next, an
//! item's letter runs it, and Escape or Alt leaves the bar.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");
const harness = @import("../../ui/core/_test/harness.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const flag = core.box_flag;
const m = core.wm.modifier;

fn start(f: *Fixture) !void {
    try f.init();
    // wide enough for every menu's name
    f.h.size = .{ .x = 800, .y = 600 };
    for (0..3) |_| try f.step();
}

/// Alt pressed and released alone.
fn tapAlt(f: *Fixture) !void {
    try f.h.push(.{ .kind = .press, .key = .alt });
    try f.h.push(.{ .kind = .release, .key = .alt });
    try f.step();
    try f.step();
}

fn isOpen(f: *Fixture, name: []const u8) bool {
    return f.h.state.ctxMenuIsOpen(.fromString(.zero, name));
}

fn underlined(f: *Fixture, name: []const u8) !bool {
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    const b = harness.findKey(root, name) orelse return error.TestUnexpectedResult;
    return b.has(flag.draw_text_fastpath_codepoint);
}

test "ide menu bar: Alt focuses it and underlines the letters, a letter opens a menu and an item's letter runs it" {
    var f: Fixture = undefined;
    try start(&f);
    defer f.deinit();
    try testing.expect(!try underlined(&f, "File"));
    try tapAlt(&f);
    try testing.expect(f.frame.panel_frame.menu_bar.focused);
    try testing.expect(try underlined(&f, "File"));

    try f.typeText("f");
    try testing.expect(isOpen(&f, "File"));
    try testing.expect(!try underlined(&f, "File"));

    // the arrows go to the next menu and back round
    try f.key(.right, 0);
    try f.step();
    try testing.expect(isOpen(&f, "Edit"));
    try f.key(.left, 0);
    try f.key(.left, 0);
    try f.step();
    try testing.expect(isOpen(&f, "Help"));
    try f.key(.right, 0);
    try f.key(.right, 0);
    try f.key(.right, 0);
    try f.step();
    try testing.expect(isOpen(&f, "Window"));

    // Window's 'i' increases the font size, and leaves the bar
    const size = f.frame.font_size;
    try f.typeText("i");
    try f.step();
    try testing.expectEqual(size + 1, f.frame.font_size);
    try testing.expect(!f.h.state.anyCtxMenuIsOpen());
    try testing.expect(!f.frame.panel_frame.menu_bar.focused);
}

test "ide menu bar: Alt with a letter opens its menu, and a bound Alt key does not focus the bar" {
    var f: Fixture = undefined;
    try start(&f);
    defer f.deinit();
    try f.h.push(.{ .kind = .press, .key = .alt });
    try f.h.push(.{ .kind = .press, .key = .o, .modifiers = m.alt });
    try f.h.push(.{ .kind = .release, .key = .o, .modifiers = m.alt });
    try f.h.push(.{ .kind = .release, .key = .alt });
    try f.step();
    try f.step();
    try testing.expect(isOpen(&f, "Format"));
    try f.key(.esc, 0);
    try testing.expect(!f.h.state.anyCtxMenuIsOpen());

    // Alt+Equal is bound: it runs, and Alt's release leaves the bar alone
    f.frame.panel_frame.menu_bar.leave();
    const size = f.frame.font_size;
    try f.h.push(.{ .kind = .press, .key = .alt });
    try f.h.push(.{ .kind = .press, .key = .equal, .modifiers = m.alt });
    try f.h.push(.{ .kind = .release, .key = .equal, .modifiers = m.alt });
    try f.h.push(.{ .kind = .release, .key = .alt });
    try f.step();
    try f.step();
    try testing.expectEqual(size + 1, f.frame.font_size);
    try testing.expect(!f.frame.panel_frame.menu_bar.focused);
}

test "ide menu bar: Escape or Alt again leaves it, and the panels have no focus meanwhile" {
    var f: Fixture = undefined;
    try start(&f);
    defer f.deinit();
    try tapAlt(&f);
    try testing.expect(f.frame.panel_frame.menu_bar.focused);
    try f.key(.esc, 0);
    try testing.expect(!f.frame.panel_frame.menu_bar.focused);
    try tapAlt(&f);
    try testing.expect(f.frame.panel_frame.menu_bar.focused);
    // a held Alt repeats its press without leaving
    try f.h.push(.{ .kind = .press, .key = .alt });
    try f.h.push(.{ .kind = .press, .key = .alt, .is_repeat = true });
    try f.h.push(.{ .kind = .release, .key = .alt });
    try f.step();
    try f.step();
    try testing.expect(!f.frame.panel_frame.menu_bar.focused);
}
