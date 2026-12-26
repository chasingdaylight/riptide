//! Tests: the Memory view's keyboard over a made-up process's memory (the
//! cursor moved, bytes typed, deleted, pasted and copied), its rows' text
//! and outline, the marks over the bytes and how the footer writes them,
//! the view with nothing stopped (#255), its zoom and its settings (#377).

const std = @import("std");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const frame_test = @import("../../_test/frame.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const made_up = @import("made_up_memory.zig");
const annotations = @import("../memory/annotations.zig");
const bars = @import("../memory/bars.zig");
const keys = @import("../memory/keys.zig");
const rows = @import("../memory/rows.zig");
const settings = @import("../memory/settings.zig");
const view = @import("../memory/view.zig");
const frames = @import("../frames.zig");

const testing = std.testing;
const core = ui.core;
const ef = core.event_flag;
const flag = core.box_flag;
const base = made_up.base;

fn move(unit: core.DeltaUnit, x: i32, y: i32, flags: core.EventFlags) core.Event {
    return .{ .kind = .navigate, .delta_unit = unit, .delta_2s32 = .{ .x = x, .y = y }, .flags = flags };
}

test "ide debugger memory: the cursor moved, bytes typed, deleted, pasted and copied" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var mem: made_up.Memory = .{};
    var c: eval.Ctx = .init(testing.allocator);
    defer c.deinit();
    try mem.scope(&c, a);
    var cur: keys.Cursor = .{ .cursor = base, .mark = base };
    const p: keys.Params = .{ .num_columns = 16, .cursor_size = 1, .allow_edits = true };
    const sp = made_up.space;

    // a cell right, a row down, Shift keeps the mark, the row's end
    _ = try keys.take(a, &c, sp, base, &cur, p, &move(.char, 1, 0, 0));
    try testing.expectEqual(base + 1, cur.cursor);
    _ = try keys.take(a, &c, sp, base, &cur, p, &move(.char, 0, 1, 0));
    try testing.expectEqual(base + 17, cur.cursor);
    _ = try keys.take(a, &c, sp, base, &cur, p, &move(.char, 1, 0, ef.keep_mark));
    try testing.expectEqual(base + 18, cur.cursor);
    try testing.expectEqual(base + 17, cur.mark);
    _ = try keys.take(a, &c, sp, base, &cur, p, &move(.line, 1, 0, 0));
    try testing.expectEqual(base + 31, cur.cursor);
    try testing.expectEqual(cur.cursor, cur.mark);

    // two digits make a byte, written at the cursor, which moves on
    cur = .{ .cursor = base + 2, .mark = base + 2 };
    const t1 = try keys.take(a, &c, sp, base, &cur, p, &.{ .kind = .text, .string = "4" });
    try testing.expect(t1.taken and cur.editing);
    try testing.expectEqual(@as(u32, 0), mem.writes);
    _ = try keys.take(a, &c, sp, base, &cur, p, &.{ .kind = .text, .string = "a" });
    try testing.expectEqual(@as(u8, 0x4a), mem.bytes[2]);
    try testing.expectEqual(base + 3, cur.cursor);
    try testing.expect(!cur.editing);
    // what is not a digit types nothing
    try testing.expect(!(try keys.take(a, &c, sp, base, &cur, p, &.{ .kind = .text, .string = "g" })).taken);

    // pasted bytes from the cursor, then the selection copied
    cur = .{ .cursor = base + 4, .mark = base + 4 };
    _ = try keys.take(a, &c, sp, base, &cur, p, &.{ .kind = .edit, .flags = ef.paste, .string = "01 02\r\n03" });
    try testing.expectEqualSlices(u8, &.{ 1, 2, 3 }, mem.bytes[4..7]);
    try testing.expectEqual(base + 7, cur.cursor);
    cur = .{ .cursor = base + 2, .mark = base + 6 };
    const copied = try keys.take(a, &c, sp, base, &cur, p, &.{ .kind = .edit, .flags = ef.copy | ef.keep_mark });
    try testing.expectEqualStrings("4a 00 01 02 03", copied.copied orelse return error.TestUnexpectedResult);

    // Delete writes zeros over the selection, which stays
    _ = try keys.take(a, &c, sp, base, &cur, p, &.{ .kind = .edit, .flags = ef.delete | ef.zero_delta_on_select, .delta_unit = .char, .delta_2s32 = .{ .x = 1, .y = 0 } });
    try testing.expectEqualSlices(u8, &.{ 0, 0, 0, 0, 0 }, mem.bytes[2..7]);
    try testing.expectEqual(base + 2, cur.cursor);
    // no writes where the view does not allow them, nor past the memory
    const ro: keys.Params = .{ .num_columns = 16, .cursor_size = 1, .allow_edits = false };
    const writes = mem.writes;
    _ = try keys.take(a, &c, sp, base, &cur, ro, &.{ .kind = .edit, .flags = ef.paste, .string = "ff" });
    try testing.expectEqual(writes, mem.writes);
    cur = .{ .cursor = base + 63, .mark = base + 63 };
    const past = try keys.take(a, &c, sp, base, &cur, p, &.{ .kind = .edit, .flags = ef.paste, .string = "01 02" });
    try testing.expectEqualStrings("Could not successfully write to memory.", past.failure orelse return error.TestUnexpectedResult);
}

test "ide debugger memory: a row's text, and the selection's outline" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("0x0000000000001000", try rows.addressText(a, base, 16));
    try testing.expectEqualStrings("0x00001000", try rows.addressText(a, base, 8));
    try testing.expectEqualStrings("Hi..!.", try rows.asciiText(a, &.{ 'H', 'i', 0, ' ', '!', 200 }));
    try testing.expectEqualStrings("0f", rows.cellText(0x0f, false));
    try testing.expectEqualStrings("x", rows.cellText(0x0f, true));
    // a selection from 0x1004 to 0x1013 over two rows of 16
    const sel: eval.core.Range = .{ .min = base + 4, .max = base + 0x13 };
    try testing.expectEqual(flag.draw_side_left | flag.draw_side_top, rows.outline(sel, base, 16, 0, base + 4));
    try testing.expectEqual(flag.draw_side_top, rows.outline(sel, base, 16, 0, base + 5));
    try testing.expectEqual(flag.draw_side_right | flag.draw_side_bottom, rows.outline(sel, base, 16, 1, base + 0x13));
    try testing.expectEqual(@as(core.BoxFlags, 0), rows.outline(sel, base, 16, 0, base + 3));
    try testing.expectEqualStrings("4a 00\n01", try keys.hexText(a, &.{ 0x4a, 0, 1 }, 15, 16));
    try testing.expectEqualStrings("1.50 KB", try bars.sizeText(a, 1536));
}

test "ide debugger memory: the stack, its frames and the bytes not read marked, the footer's names" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var marks = try annotations.Marks.init(a, .{ .min = 0x100, .max = 0x140 });
    var rs: [3]frames.Row = @splat(.{ .place = .{}, .vaddr = 0, .regs = std.mem.zeroes(frames.RegBlock) });
    rs[0].regs.rsp = 0x108;
    rs[0].place.procedure = "inner";
    rs[1].regs.rsp = 0x118;
    rs[1].place.procedure = "outer";
    rs[2].regs.rsp = 0x130;
    rs[2].place.procedure = "main";
    try annotations.addStack(&marks, a, .{ .name = "main_thread", .base = 0x200, .rows = &rs });
    // the stack from the first frame's top, the frames' parts by the
    // function each belongs to
    try testing.expectEqual(@as(?*const annotations.Annotation, null), marks.last(0x107));
    try testing.expectEqualStrings("inner", (marks.last(0x108) orelse return error.TestUnexpectedResult).name);
    try testing.expectEqualStrings("outer", (marks.last(0x118) orelse return error.TestUnexpectedResult).name);
    try testing.expectEqualStrings("main_thread", (marks.last(0x13f) orelse return error.TestUnexpectedResult).name);
    // a variable with a member, and the footer's text for its byte
    const v = (try marks.add(a, .{ .name = "s", .color = "code_local", .shade = 0, .range = .{ .min = 0x110, .max = 0x118 } })) orelse return error.TestUnexpectedResult;
    _ = v;
    _ = try marks.add(a, .{ .name = "x", .color = "code_local", .shade = 0, .range = .{ .min = 0x110, .max = 0x114 }, .dot_access = true });
    const parts = try bars.annotationText(a, &marks, 0x110);
    var names: std.ArrayList(u8) = .empty;
    for (parts) |an| try names.print(a, "{s}{s}", .{ if (names.items.len == 0) "" else if (an.dot_access) "." else " / ", an.name });
    try testing.expectEqualStrings("s.x / inner / main_thread", names.items);
    // bytes not read are that alone
    var bad: [1]u64 = .{1 << 0x11};
    try annotations.addUnmapped(&marks, a, &bad);
    try testing.expectEqualStrings("(unmapped address)", (marks.last(0x111) orelse return error.TestUnexpectedResult).name);
    try testing.expectEqual(@as(usize, 1), marks.at(0x111).len);
}

test "ide debugger memory: the view's range and columns, and the view with nothing stopped" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var c: eval.Ctx = .init(testing.allocator);
    defer c.deinit();
    var mem: made_up.Memory = .{};
    try mem.scope(&c, a);
    try testing.expectEqual(view.whole, try view.viewRange(&c, "", 0));
    // an address: 16 KB from it, or the size asked for
    try testing.expectEqual(eval.core.Range{ .min = base, .max = base + 16 * 1024 }, try view.viewRange(&c, "0x1000", 0));
    try testing.expectEqual(eval.core.Range{ .min = base, .max = base + 32 }, try view.viewRange(&c, "0x1000", 32));

    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.frame.queue.push(view.name, .{ .panel = f.frame.tree.focused.id });
    try f.step();
    try f.step();
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    try testing.expect(harness.findString(root, "Nothing is stopped.") != null);
}

test "ide debugger memory: a 32-bit process's memory ends at 4 GB" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var c: eval.Ctx = .init(testing.allocator);
    defer c.deinit();
    var mem: made_up.Memory = .{ .arch = .x86 };
    try mem.scope(&c, arena.allocator());
    try testing.expectEqual(eval.core.Range{ .min = 0, .max = 1 << 32 }, try view.viewRange(&c, "", 0));
}

test "ide debugger memory: a local whose address is wrong, at the end of the address space" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var c: eval.Ctx = .init(testing.allocator);
    defer c.deinit();
    var mem: made_up.Memory = .{};
    try mem.scope(&c, a);
    var locals: eval.maps.NumMap = .{};
    const expr = "*(uint64 *)0xfffffffffffffffc";
    const e = try eval.bundles.evalFromString(&c, expr);
    try testing.expect(e.irtree.mode == .offset and e.space.eql(made_up.space));
    try testing.expectEqual(0xfffffffffffffffc, e.value.int);
    try locals.insert(a, expr, 1);
    c.ir.locals_map = &locals;
    var marks = try annotations.Marks.init(a, .{ .min = 0x100, .max = 0x120 });
    var vars: std.ArrayList(u32) = .empty;
    try annotations.addLocals(&marks, a, &c, made_up.space, &vars);
    try testing.expectEqual(@as(usize, 0), vars.items.len);
}

test "ide debugger memory: Ctrl with the wheel zooms by a tenth a notch, within its range" {
    var h: harness.Harness = .init(null);
    defer h.deinit();
    const ctrl = core.wm.modifier.ctrl;
    try h.push(.{ .kind = .scroll, .modifiers = ctrl, .delta_2f32 = .{ .x = 0, .y = -1 } });
    try h.push(.{ .kind = .scroll, .modifiers = ctrl, .delta_2f32 = .{ .x = 0, .y = -1 } });
    // a plain turn of the wheel scrolls, and is left for the list
    try h.push(.{ .kind = .scroll, .delta_2f32 = .{ .x = 0, .y = 1 } });
    var s = try h.begin();
    try testing.expectApproxEqAbs(@as(f32, 1.2), view.zoomFromWheel(s, 1) orelse return error.TestUnexpectedResult, 0.001);
    try testing.expectEqual(@as(?f32, null), view.zoomFromWheel(s, 1));
    try h.end();
    try h.push(.{ .kind = .scroll, .modifiers = ctrl, .delta_2f32 = .{ .x = 0, .y = 1 } });
    s = try h.begin();
    try testing.expectEqual(@as(?f32, 0.5), view.zoomFromWheel(s, 0.55));
    try h.end();
}

test "ide debugger memory: the tab's settings have the schema's switches" {
    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    try f.frame.queue.push(view.name, .{ .panel = f.frame.tree.focused.id });
    try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try f.frame.panel_frame.push(.tab_settings, .{ .panel = f.frame.tree.focused.id, .tab = tab.id });
    for (0..3) |_| try f.step();
    try testing.expect(f.frame.panel_frame.tab_settings.open);
    try testing.expect(settings.of(tab).allow_mutation);
    try f.click(.left, "###allow_mutation");
    try testing.expect(!settings.of(tab).allow_mutation);
}
