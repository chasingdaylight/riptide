//! Tests: the completion list's keys and clicks, the call helper and the
//! hover box built, and where the editor says its cursor and the mouse are.

const std = @import("std");
const core = @import("../../core/__root__.zig");
const editor = @import("../__root__.zig");
const view_test = @import("view.zig");

const testing = std.testing;
const cl = editor.completion_list;
const ef = core.event_flag;

const rows = [_]cl.Row{
    .{ .label = "alpha", .detail = "fn alpha() void", .documentation = "The first.\n\nSecond paragraph." },
    .{ .label = "alphabet" },
    .{ .label = "beta" },
};

const window: core.Bounds = .{ .min = .{ .x = 0, .y = 0 }, .max = .{ .x = 600, .y = 400 } };

/// A frame of the list at (10, 20), with the keys taken first.
fn listFrame(fx: *view_test.Fixture, list: *cl.List) !struct { keys: cl.Outcome, built: cl.Outcome } {
    const ui = try fx.h.begin();
    _ = try ui.push(.font_size, 12);
    defer _ = ui.pop(.font_size);
    const keys = cl.keys(ui, list, rows.len);
    const built = try cl.build(ui, list, &rows, "al", .{ .x = 10, .y = 20 }, window, .{ .code = fx.code });
    try fx.h.end();
    return .{ .keys = keys, .built = built };
}

test "completion list: arrows move, Return and Tab choose, Escape cancels" {
    var fx: view_test.Fixture = undefined;
    try fx.init(3);
    defer fx.deinit();
    var list: cl.List = .{};
    _ = try listFrame(&fx, &list);
    try testing.expectEqual(0, cl.selected(&list, rows.len));

    // down twice, then up: the second row; the move's events are the list's
    for ([_]i32{ 1, 1, -1 }) |d| try fx.h.push(.{ .kind = .navigate, .flags = ef.explicit_directional | ef.secondary, .delta_unit = .char, .delta_2s32 = .{ .x = 0, .y = d } });
    _ = try listFrame(&fx, &list);
    try testing.expectEqual(1, cl.selected(&list, rows.len));

    // Return, typed as a new line, chooses it
    try fx.h.push(.{ .kind = .text, .string = "\n" });
    const r = try listFrame(&fx, &list);
    try testing.expectEqual(cl.Outcome{ .chosen = 1 }, r.keys);

    // Tab chooses; left and right are not the list's
    try fx.h.push(.{ .kind = .navigate, .flags = ef.secondary, .delta_unit = .char, .delta_2s32 = .{ .x = 0, .y = 1 } });
    try testing.expectEqual(cl.Outcome{ .chosen = 1 }, (try listFrame(&fx, &list)).keys);
    try fx.h.push(.{ .kind = .navigate, .flags = ef.explicit_directional, .delta_unit = .char, .delta_2s32 = .{ .x = 1, .y = 0 } });
    _ = try listFrame(&fx, &list);
    try testing.expectEqual(1, cl.selected(&list, rows.len));

    try fx.h.push(.{ .kind = .press, .slot = .cancel });
    try testing.expectEqual(cl.Outcome.canceled, (try listFrame(&fx, &list)).keys);
}

test "completion list: a click chooses its row, a press outside cancels" {
    var fx: view_test.Fixture = undefined;
    try fx.init(3);
    defer fx.deinit();
    var list: cl.List = .{};
    for (0..3) |_| _ = try listFrame(&fx, &list);
    // the third row
    const box = fx.h.state.boxFromKey(core.Key.fromString(try rootKey(&fx), "###completion_list")) orelse return error.TestExpectedList;
    const row_h = box.rect.size().y / 3;
    try fx.h.moveMouse(40, 20 + row_h * 2.5);
    _ = try listFrame(&fx, &list);
    try fx.h.press(.left);
    _ = try listFrame(&fx, &list);
    try fx.h.release(.left);
    try testing.expectEqual(cl.Outcome{ .chosen = 2 }, (try listFrame(&fx, &list)).built);

    try fx.h.moveMouse(590, 390);
    try fx.h.press(.left);
    try testing.expectEqual(cl.Outcome.canceled, (try listFrame(&fx, &list)).built);
}

test "call helper and hover box: built at their places" {
    var fx: view_test.Fixture = undefined;
    try fx.init(3);
    defer fx.deinit();
    var height: f32 = 0;
    var over = false;
    try fx.h.moveMouse(60, 110);
    for (0..20) |_| {
        const ui = try fx.h.begin();
        _ = try ui.push(.font_size, 12);
        height = try editor.call_helper.build(ui, .{ .label = "f(a: u8, b: u8)", .active_start = 9, .active_end = 14, .documentation = "The second." }, .{ .x = 50, .y = 30 }, fx.code);
        const notes = [_]editor.Note{.{ .line = 0, .severity = .@"error", .message = "bad" }};
        over = try editor.hover_box.build(ui, .{ .notes = &notes, .text = "```zig\nconst x: u8\n```" }, .{ .x = 50, .y = 100 }, window, fx.code);
        _ = ui.pop(.font_size);
        try fx.h.end();
    }
    try testing.expect(height > 12);
    try testing.expect(over);
    const helper = fx.h.state.boxFromKey(core.Key.fromString(try rootKey(&fx), "###top_level_window_callee_helper")) orelse return error.TestExpectedHelper;
    try testing.expectEqual(@as(f32, 50), helper.rect.min.x);
    const arg = fx.h.state.boxFromKey(core.Key.fromString(helper.key, "###active_arg"));
    try testing.expect(arg != null);
}

test "editor: the cursor's anchor, and where the mouse rests" {
    var fx: view_test.Fixture = undefined;
    try fx.init(10);
    defer fx.deinit();
    try fx.buf.setSelections(&.{.at(fx.buf.lineStart(2) + 3)}, 0);
    _ = try fx.frame(true);
    var r = try fx.frame(true);
    const anchor = r.cursor_anchor orelse return error.TestExpectedAnchor;
    try fx.buf.setSelections(&.{.at(fx.buf.lineStart(3) + 3)}, 0);
    r = try fx.frame(true);
    const lower = r.cursor_anchor orelse return error.TestExpectedAnchor;
    try testing.expect(lower.y > anchor.y);
    try testing.expectEqual(anchor.x, lower.x);

    try testing.expect(r.hover == null);
    try fx.h.moveMouse(anchor.x, anchor.y - 3);
    _ = try fx.frame(true);
    r = try fx.frame(true);
    const h = r.hover orelse return error.TestExpectedHover;
    try testing.expectEqual(2, fx.buf.lineOf(h.off));
    try testing.expectEqual(anchor.y, h.anchor.y);
}

fn rootKey(fx: *view_test.Fixture) !core.Key {
    const root = fx.h.state.rootBox() orelse return error.TestExpectedRoot;
    return root.key;
}
