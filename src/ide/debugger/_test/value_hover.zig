//! Tests: the value hover's timing and what it shows, its table floating
//! in the window while a thread is stopped, and Alt+W toggling the watch
//! at the cursor (#258).
// cspell:ignore vaddr

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const frame_test = @import("../../_test/frame.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const text = @import("rstd").text;
const ui = @import("../../../ui/__root__.zig");
const Hover = @import("../hover/Hover.zig");
const at = @import("../hover/at.zig");
const follow = @import("../hover/follow.zig");
const frames = @import("../frames.zig");
const made_up = @import("made_up_memory.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const delay = Hover.open_delay_us;

test "ide debugger hover: it opens once the mouse rests past the delay, and closes the delay after it leaves" {
    var h: Hover = .init(testing.allocator);
    defer h.deinit();
    const pos: ui.core.PointF32 = .{ .x = 5, .y = 6 };
    try h.set(1000, false, pos, "x");
    try testing.expect(h.changed and !h.isOpen(1000, false) and h.waiting(1000));
    // twice in a frame, or with a button held: nothing
    try h.set(1000, false, pos, "y");
    try h.set(2000, true, pos, "y");
    try testing.expectEqualStrings("x", h.string.items);
    try h.set(1000 + delay + 1, false, pos, "x");
    try testing.expect(h.isOpen(1000 + delay + 1, false));
    try testing.expect(!h.isOpen(1000 + delay + 1, true));
    try testing.expect(h.isOpen(delay * 2, false));
    try testing.expect(!h.isOpen(1001 + delay * 2, false));
    // set in the last frame: open however long that frame took
    h.nextFrame();
    try testing.expect(h.isOpen(10 * delay, false));
    h.nextFrame();
    try testing.expect(!h.isOpen(10 * delay, false));
    // another expression begins the wait again
    try h.set(5 * delay, false, pos, "y");
    try testing.expect(!h.isOpen(5 * delay, false));
    h.clear();
    try testing.expect(!h.isOpen(5 * delay, false) and !h.waiting(5 * delay));
}

test "ide debugger hover: a value in the debuggee's memory shows, a selection's any value, an error none" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mem: made_up.Memory = .{};
    var c: eval.Ctx = .init(testing.allocator);
    defer c.deinit();
    try mem.scope(&c, a);
    const in_memory = try eval.bundles.evalFromString(&c, "*((int32 *)0x1000)");
    try testing.expect(follow.shows(&in_memory, false));
    // a type has no value: only selected
    const ty = try eval.bundles.evalFromString(&c, "int32");
    try testing.expect(!follow.shows(&ty, false) and follow.shows(&ty, true));
    const missing = try eval.bundles.evalFromString(&c, "nothing_here");
    try testing.expect(!follow.shows(&missing, true));
}

test "ide debugger hover: the expression under the mouse, or the selection it is in, or at the cursor" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var buf: text.Buffer = try .initText(testing.allocator, "int t = s.items[2];\nx;\n");
    defer buf.deinit();
    const items = 10;
    const found = (try at.mouse(a, &buf, "a.c", items)) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("s.items", found.text);
    try testing.expectEqual(8, found.min);
    // a selection over two lines: its part on the mouse's line
    try buf.setSelections(&.{.{ .cursor = 8, .mark = 21 }}, 0);
    const sel = (try at.mouse(a, &buf, "a.c", items)) orelse return error.TestUnexpectedResult;
    try testing.expect(sel.explicit);
    try testing.expectEqualStrings("s.items[2];", sel.text);
    try testing.expectEqualStrings("s.items[2];\nx", ((try at.cursor(a, &buf, "a.c")) orelse return error.TestUnexpectedResult).text);
    // the cursor on a name, or just after it
    try buf.setSelections(&.{.at(items)}, 0);
    try testing.expectEqualStrings("s.items", ((try at.cursor(a, &buf, "a.c")) orelse return error.TestUnexpectedResult).text);
    try buf.setSelections(&.{.at(21)}, 0);
    try testing.expectEqualStrings("x", ((try at.cursor(a, &buf, "a.c")) orelse return error.TestUnexpectedResult).text);
    try buf.setSelections(&.{.at(7)}, 0);
    try testing.expectEqual(null, try at.cursor(a, &buf, "a.c"));
}

fn has(f: *Fixture, string: []const u8) bool {
    const root = f.h.state.rootBox() orelse return false;
    return harness.findString(root, string) != null;
}

/// Sets the hover each frame, as a resting mouse does, until it opens.
fn rest(f: *Fixture, string: []const u8) !void {
    const h = &f.frame.debugger.tables.hover;
    for (0..100) |_| {
        try h.set(f.h.now_us, false, .{ .x = 20, .y = 40 }, string);
        try f.step();
        if (h.shown) return;
    }
    return error.TestUnexpectedResult;
}

test "ide debugger hover: the value floats once the mouse rests, stays while pressed, and Escape ends it" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const d = &f.frame.debugger;
    const rows = [_]frames.Row{.{ .place = .{ .file = "a.c", .line = 1 }, .vaddr = 0, .regs = std.mem.zeroes(frames.RegBlock) }};
    d.stopped = .{ .thread = .{ .index = 1, .gen = 1 }, .process = .{ .index = 2, .gen = 1 }, .vaddr = 0 };
    d.stack.rows = &rows;
    defer {
        d.stack.rows = &.{};
        d.stopped = null;
    }
    try f.h.moveMouse(200, 250);
    try f.step();
    try rest(&f, "6 * 7");
    try testing.expect(has(&f, "42"));
    // as wide as its row needs, far less than 70 ems, at the place it was set
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    const box = harness.findKey(root, "###value_hover") orelse return error.TestUnexpectedResult;
    try testing.expect(box.rect.size().x > 20 and box.rect.size().x < 200);
    try testing.expectEqual(20, box.rect.min.x);
    // the mouse over it: it stays
    try f.h.moveMouse(40, 50);
    for (0..40) |_| try f.step();
    try testing.expect(d.tables.hover.shown and !d.tables.hover.focused);
    // the mouse elsewhere: it closes the delay after
    try f.h.moveMouse(200, 250);
    for (0..40) |_| try f.step();
    try testing.expect(!d.tables.hover.shown and !has(&f, "42"));

    // pressed, it stays; Escape ends it
    try rest(&f, "6 * 7");
    try f.h.moveMouse(40, 50);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.release(.left);
    try f.step();
    try f.h.moveMouse(200, 250);
    for (0..40) |_| try f.step();
    try testing.expect(d.tables.hover.focused and has(&f, "42"));
    try f.key(.esc, 0);
    try testing.expect(!d.tables.hover.shown and !has(&f, "42"));
    try testing.expectEqual(0, d.tables.hover.string.items.len);
}

fn watches(f: *Fixture) []const []const u8 {
    const p = if (f.frame.projects.current) |*p| p else return &.{};
    return p.settings.debugging.watches.items;
}

test "ide debugger hover: Alt+W watches the expression at the cursor, and again takes it out" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = testing.io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    const doc = try f.frame.documents.adopt("calc.c", try testing.allocator.dupe(u8, "int t = s.items[2];\n"));
    try f.frame.openFile("calc.c");
    try f.step();
    try f.step();

    const alt = ui.core.wm.modifier.alt;
    try doc.buf.setSelections(&.{.at(10)}, 0);
    try f.key(.w, alt);
    try testing.expectEqual(1, watches(&f).len);
    try testing.expectEqualStrings("s.items", watches(&f)[0]);
    // the binding, not the Window menu
    try testing.expect(!f.h.state.ctxMenuIsOpen(.fromString(.zero, "Window")));
    try f.key(.w, alt);
    try testing.expectEqual(0, watches(&f).len);
    // a selection, as it is
    try doc.buf.setSelections(&.{.{ .cursor = 8, .mark = 18 }}, 0);
    try f.key(.w, alt);
    try testing.expectEqualStrings("s.items[2]", watches(&f)[0]);
}

test "ide debugger hover: Toggle Watch Expression At Mouse, on Alt+Shift+W, watches what the mouse was on in the last frame" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = testing.io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    const h = &f.frame.debugger.tables.hover;
    try h.setAtMouse("deb_counter");
    try f.key(.w, ui.core.wm.modifier.alt | ui.core.wm.modifier.shift);
    try testing.expectEqual(1, watches(&f).len);
    try testing.expectEqualStrings("deb_counter", watches(&f)[0]);
    // a frame later the mouse is on nothing
    try testing.expectEqual(null, h.atMouse());
    try f.frame.queue.push("toggle_watch_expr_at_mouse", .{});
    try f.step();
    try testing.expectEqual(1, watches(&f).len);
    try testing.expectEqualStrings("No expression at the mouse", f.frame.status);
}
