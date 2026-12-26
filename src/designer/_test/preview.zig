const std = @import("std");

const Form = @import("../../form/Form.zig");
const layout = @import("../../form/layout.zig");
const preview = @import("../preview.zig");

const testing = std.testing;

const form: Form = .{
    .title = "Preview",
    .width = 300,
    .height = 200,
    .min_width = 200,
    .controls = &.{
        .{ .id = 1, .kind = .textbox, .name = "name", .x = 10, .y = 10, .width = 120, .height = 23, .flags = .initOne(.password) },
        .{ .id = 2, .kind = .button, .name = "ok", .text = "OK", .x = 10, .y = 40, .width = 80, .height = 26, .flags = .initOne(.disabled) },
        .{ .id = 3, .kind = .label, .name = "note", .text = "hidden", .x = 10, .y = 70, .width = 80, .height = 20, .flags = .initOne(.hidden), .alignment = .right },
        .{ .id = 4, .kind = .checkbox, .name = "loud", .text = "Loud", .x = 10, .y = 100, .width = 80, .height = 20 },
    },
    .tab_order = &.{ 4, 1, 2, 3 },
    .menu = &.{ .{ .text = "File", .letter = 'F' }, .{ .depth = 1, .text = "Close", .click = "close" } },
};

const ws_child = 0x40000000;
const ws_visible = 0x10000000;
const ws_disabled = 0x08000000;
const ws_tabstop = 0x00010000;
const ws_clipsiblings = 0x04000000;

test "preview: the window and controls the standard files would make, scaled" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const p = try preview.plan(arena.allocator(), &form, 144);
    try testing.expectEqualStrings("Preview", p.title);
    try testing.expectEqual(.{ 450, 300, 300, 0 }, .{ p.width, p.height, p.min_width, p.min_height });
    try testing.expectEqual(4, p.children.len);
    const name = p.children[0];
    try testing.expectEqualStrings("EDIT", name.class);
    try testing.expectEqual(.{ 15, 15, 180, 35 }, .{ name.x, name.y, name.width, name.height });
    // ES_PASSWORD, a tab stop, shown, with its edge
    try testing.expectEqual(ws_child | ws_visible | ws_clipsiblings | ws_tabstop | 0x0080 | 0x0020, name.style);
    try testing.expectEqual(0x200, name.ex_style);
    try testing.expect(p.children[1].style & ws_disabled != 0);
    try testing.expectEqualStrings("OK", p.children[1].text);
    // hidden as at run time, unlike on the design surface; SS_RIGHT
    try testing.expectEqual(ws_child | ws_clipsiblings | 0x0002, p.children[2].style);
    try testing.expectEqual(2, p.menu.len);
    try testing.expectEqualSlices(usize, &.{ 3, 0, 1, 2 }, p.tab_order);
}

test "preview: Tab goes by the tab order, past what takes no focus" {
    const order = [_]usize{ 3, 0, 1, 2 };
    // the disabled button and the hidden label take none
    const stops = [_]bool{ true, false, false, true };
    try testing.expectEqual(3, preview.nextTabStop(&order, &stops, null, false));
    try testing.expectEqual(0, preview.nextTabStop(&order, &stops, 3, false));
    try testing.expectEqual(3, preview.nextTabStop(&order, &stops, 0, false));
    try testing.expectEqual(0, preview.nextTabStop(&order, &stops, 3, true));
    try testing.expectEqual(0, preview.nextTabStop(&order, &stops, null, true));
    // from a control that takes no focus, the next after it
    try testing.expectEqual(3, preview.nextTabStop(&order, &stops, 1, false));
    try testing.expectEqual(null, preview.nextTabStop(&order, &.{ false, false, false, false }, null, false));
    // an empty order has none
    try testing.expectEqual(null, preview.nextTabStop(&.{}, &stops, null, false));
}

test "preview: the arrows go round a group by the rows' order" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const boxed: Form = .{ .width = 300, .height = 200, .controls = &.{
        .{ .id = 1, .kind = .radio, .name = "free_1", .x = 10, .y = 150, .width = 80, .height = 20 },
        .{ .id = 2, .kind = .groupbox, .name = "box", .x = 10, .y = 10, .width = 200, .height = 100 },
        .{ .id = 3, .kind = .radio, .name = "boxed_1", .x = 20, .y = 30, .width = 80, .height = 20 },
        .{ .id = 4, .kind = .label, .name = "note", .x = 100, .y = 150, .width = 80, .height = 20 },
        .{ .id = 5, .kind = .radio, .name = "free_2", .x = 10, .y = 170, .width = 80, .height = 20 },
        .{ .id = 6, .kind = .radio, .name = "boxed_2", .x = 20, .y = 50, .width = 80, .height = 20 },
        .{ .id = 7, .kind = .radio, .name = "boxed_3", .x = 20, .y = 70, .width = 80, .height = 20 },
    } };
    const children = (try preview.plan(arena.allocator(), &boxed, 96)).children;
    // one in the box disabled or hidden
    const usable = [_]bool{ true, true, true, true, true, false, true };
    try testing.expectEqual(4, preview.nextGroupItem(children, &usable, 0, false));
    try testing.expectEqual(0, preview.nextGroupItem(children, &usable, 4, false));
    try testing.expectEqual(6, preview.nextGroupItem(children, &usable, 2, false));
    try testing.expectEqual(2, preview.nextGroupItem(children, &usable, 6, false));
    try testing.expectEqual(6, preview.nextGroupItem(children, &usable, 2, true));
    // past a tab control, which would keep the focus
    var with_tabs = children[0..7].*;
    with_tabs[4].kind = .tabs;
    try testing.expectEqual(0, preview.nextGroupItem(&with_tabs, &usable, 0, false));
    // from none, in the first one's group
    try testing.expectEqual(0, preview.nextGroupItem(children, &usable, null, false));
    try testing.expectEqual(4, preview.nextGroupItem(children, &usable, null, true));
    try testing.expectEqual(null, preview.nextGroupItem(&.{}, &.{}, null, false));

    // Tab stops at one radio button of each group: the first by the tab order, or the one checked
    const order = [_]usize{ 4, 0, 5, 2, 6, 1, 3 };
    const none: [7]bool = @splat(false);
    var stops = [_]bool{ true, false, true, false, true, false, true };
    preview.oneRadioStop(children, &order, &none, &stops);
    try testing.expectEqual([_]bool{ false, false, true, false, true, false, false }, stops);
    stops = .{ true, false, true, false, true, false, true };
    preview.oneRadioStop(children, &order, &.{ true, false, false, false, false, true, true }, &stops);
    try testing.expectEqual([_]bool{ true, false, false, false, false, false, true }, stops);
}

test "preview: a form with no tab order of its own tabs by its rows" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var plain = form;
    plain.tab_order = null;
    const p = try preview.plan(arena.allocator(), &plain, 96);
    try testing.expectEqualSlices(usize, &.{ 0, 1, 2, 3 }, p.tab_order);
    try testing.expectEqual(.{ 300, 200 }, .{ p.width, p.height });
}

test "preview: anchored and docked controls follow the window's size" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const docked: Form = .{ .width = 300, .height = 200, .controls = &.{
        .{ .id = 1, .kind = .label, .name = "kept", .x = 10, .y = 10, .width = 80, .height = 20 },
        .{ .id = 2, .kind = .button, .name = "ok", .x = 200, .y = 160, .width = 80, .height = 26, .anchor = .{ .right = true, .bottom = true } },
        .{ .id = 3, .kind = .listbox, .name = "list", .x = 0, .y = 0, .width = 100, .height = 178, .dock = .left },
        .{ .id = 4, .kind = .statusbar, .name = "bar", .x = 0, .y = 178, .width = 300, .height = 22 },
    } };
    const p = try preview.plan(arena.allocator(), &docked, 96);
    var places: [4]?layout.Rect = undefined;
    preview.layOut(&p, 400, 250, 22, &places);
    try testing.expectEqual(null, places[0]);
    try testing.expectEqual(layout.Rect{ .x = 300, .y = 210, .width = 80, .height = 26 }, places[1]);
    try testing.expectEqual(layout.Rect{ .x = 0, .y = 0, .width = 100, .height = 228 }, places[2]);
    try testing.expectEqual(null, places[3]);
}

test "preview: a label's & letter names the label Tab goes on from" {
    const letters: Form = .{
        .title = "Letters",
        .width = 300,
        .height = 200,
        .controls = &.{
            .{ .id = 1, .kind = .label, .name = "name_label", .text = "&Name:", .x = 10, .y = 10, .width = 80, .height = 20 },
            .{ .id = 2, .kind = .textbox, .name = "name", .x = 100, .y = 10, .width = 120, .height = 23 },
            .{ .id = 3, .kind = .label, .name = "code_label", .text = "A && B, &Code", .x = 10, .y = 40, .width = 80, .height = 20 },
            .{ .id = 4, .kind = .button, .name = "go", .text = "&Go", .x = 100, .y = 40, .width = 80, .height = 26 },
            .{ .id = 5, .kind = .label, .name = "gone", .text = "&Hidden", .x = 10, .y = 70, .width = 80, .height = 20, .flags = .initOne(.hidden) },
        },
    };
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const p = try preview.plan(arena.allocator(), &letters, 96);
    const usable = [_]bool{ true, true, true, true, false };
    try testing.expectEqual(0, preview.labelWithLetter(p.children, &usable, 'n'));
    try testing.expectEqual(0, preview.labelWithLetter(p.children, &usable, 'N'));
    try testing.expectEqual(2, preview.labelWithLetter(p.children, &usable, 'c'));
    // a button's letter is the dialog manager's, `&&` is no letter, and a hidden label has none
    try testing.expectEqual(null, preview.labelWithLetter(p.children, &usable, 'g'));
    try testing.expectEqual(null, preview.labelWithLetter(p.children, &usable, 'b'));
    try testing.expectEqual(null, preview.labelWithLetter(p.children, &usable, 'h'));
}
