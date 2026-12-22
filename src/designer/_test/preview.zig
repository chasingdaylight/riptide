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
    try testing.expectEqual(ws_child | ws_visible | ws_tabstop | 0x0080 | 0x0020, name.style);
    try testing.expectEqual(0x200, name.ex_style);
    try testing.expect(p.children[1].style & ws_disabled != 0);
    try testing.expectEqualStrings("OK", p.children[1].text);
    // hidden as at run time, unlike on the design surface; SS_RIGHT
    try testing.expectEqual(ws_child | 0x0002, p.children[2].style);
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
    // a form with no order of its own leaves Tab to the dialog manager
    try testing.expectEqual(null, preview.nextTabStop(&.{}, &stops, null, false));
}

test "preview: a form with no tab order of its own has none in the preview" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var plain = form;
    plain.tab_order = null;
    const p = try preview.plan(arena.allocator(), &plain, 96);
    try testing.expectEqual(0, p.tab_order.len);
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
