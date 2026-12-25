//! Tests: the panel tree read from and written as config text.

const std = @import("std");
const config = @import("../config.zig");
const Panel = @import("../Panel.zig");
const Tree = @import("../Tree.zig");

const testing = std.testing;

/// The reference's default layout, as it writes it, with other views.
const layout =
    \\window: split_x panels:
    \\{
    \\  0.700000:
    \\  {
    \\    code: selected
    \\    notes
    \\    selected
    \\  }
    \\  0.300000:
    \\  {
    \\    0.250000: files: selected
    \\    0.500000:
    \\    {
    \\      watch: selected
    \\      output
    \\      tabs_on_bottom
    \\    }
    \\    0.250000: symbols: selected
    \\  }
    \\}
    \\
;

fn child(panel: *const Panel, i: usize) !*Panel {
    var it = panel.first;
    var n: usize = 0;
    while (it) |c| : (it = c.next) {
        if (n == i) return c;
        n += 1;
    }
    return error.TestUnexpectedResult;
}

test "config: a layout's text read into panels, tabs and the focus" {
    var tree = try config.read(testing.allocator, layout);
    defer tree.deinit();
    try testing.expectEqual(.x, tree.root.split_axis);
    try testing.expectEqual(@as(u64, 2), tree.root.child_count);
    const code = try child(tree.root, 0);
    const right = try child(tree.root, 1);
    try testing.expectApproxEqAbs(0.7, code.pct_of_parent, 1e-6);
    try testing.expectEqual(.y, right.split_axis);
    try testing.expectEqual(@as(usize, 2), code.tabs.items.len);
    try testing.expectEqualStrings("notes", code.tabs.items[1].view);
    try testing.expectEqual(code.tabs.items[0], code.selected_tab);
    try testing.expectEqual(code, tree.focused);
    const watch = try child(right, 1);
    try testing.expectApproxEqAbs(0.5, watch.pct_of_parent, 1e-6);
    try testing.expectEqual(.max, watch.tab_side);
    try testing.expectEqualStrings("watch", (watch.selected_tab orelse return error.TestUnexpectedResult).view);
    try testing.expectEqualStrings("symbols", (try child(right, 2)).tabs.items[0].view);
}

test "config: written as it was read" {
    var tree = try config.read(testing.allocator, layout);
    defer tree.deinit();
    const text = try config.write(testing.allocator, &tree);
    defer testing.allocator.free(text);
    try testing.expectEqualStrings(layout, text);
}

test "config: a root split along y, a parent focused, a panel with no tab" {
    var tree: Tree = try .init(testing.allocator, .y);
    defer tree.deinit();
    const top = tree.root;
    const bottom = try tree.split(top, .down);
    _ = try tree.openTab(top, "a");
    _ = try tree.split(bottom, .right);
    tree.focusPanel(bottom.parent orelse return error.TestUnexpectedResult);
    const text = try config.write(testing.allocator, &tree);
    defer testing.allocator.free(text);
    var back = try config.read(testing.allocator, text);
    defer back.deinit();
    const again = try config.write(testing.allocator, &back);
    defer testing.allocator.free(again);
    try testing.expectEqualStrings(text, again);
    try testing.expectEqual(.y, back.root.split_axis);
    try testing.expect(!back.focused.isLeaf());
    try testing.expectEqual(@as(u64, 2), back.focused.child_count);
}

test "config: text without panels is refused" {
    try testing.expectError(error.NoPanels, config.read(testing.allocator, "window: split_x"));
    try testing.expectError(error.NoPanels, config.read(testing.allocator, "\"unclosed"));
}

test "config: a tab's settings read, written and read back" {
    const text =
        \\window: panels:
        \\{
        \\  code:
        \\  {
        \\    expression: "a.zig"
        \\    font_size: 14
        \\    show_line_numbers: 0
        \\    selected
        \\  }
        \\  notes
        \\  selected
        \\}
        \\
    ;
    var tree = try config.read(testing.allocator, text);
    defer tree.deinit();
    const tab = tree.root.tabs.items[0];
    try testing.expectEqualStrings("a.zig", tab.expr);
    try testing.expectEqualStrings("14", tab.setting("font_size") orelse return error.TestUnexpectedResult);
    try testing.expectEqualStrings("0", tab.setting("show_line_numbers") orelse return error.TestUnexpectedResult);
    try testing.expectEqual(tab, tree.root.selected_tab);
    try testing.expect(tree.root.tabs.items[1].setting("font_size") == null);
    const same = try config.write(testing.allocator, &tree);
    defer testing.allocator.free(same);
    try testing.expectEqualStrings(text, same);

    // a setting taken out, another set
    try tree.setTabSetting(tab, "show_line_numbers", "");
    try tree.setTabSetting(tree.root.tabs.items[1], "font_size", "9");
    try tree.setTabSetting(tab, "font_size", "15");
    const written = try config.write(testing.allocator, &tree);
    defer testing.allocator.free(written);
    var back = try config.read(testing.allocator, written);
    defer back.deinit();
    try testing.expectEqualStrings("15", back.root.tabs.items[0].setting("font_size") orelse return error.TestUnexpectedResult);
    try testing.expect(back.root.tabs.items[0].setting("show_line_numbers") == null);
    try testing.expectEqualStrings("9", back.root.tabs.items[1].setting("font_size") orelse return error.TestUnexpectedResult);
}
