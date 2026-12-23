//! Tests: the designer's steps go into its files' undo trees and are tied
//! to them (#146): undone in the designer across the files they changed,
//! followed when a file is undone by itself, built on text typed between.

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Tied = @import("tied.zig").Tied;

const testing = std.testing;
const gpa = testing.allocator;

const one_button: Form = .{ .title = "Main", .prefix = "T_", .controls = &.{
    .{ .kind = .button, .name = "T_OK", .text = "OK", .x = 8, .y = 8, .width = 80, .height = 24 },
} };

fn expectHas(t: *const Tied, part: usize, want: []const u8, has: bool) !void {
    const got = try t.textOf(gpa, part);
    defer gpa.free(got);
    try testing.expectEqual(has, std.mem.find(u8, got, want) != null);
}

test "linked undo: a move in a Zig form is a step of its file, undone and redone" {
    var t: Tied = undefined;
    try t.init(gpa, .zig, &one_button);
    defer t.deinit();
    const s = &t.session;
    const h = &t.buffers[0].history;
    try s.place(0, .{ .x = 40, .y = 8, .width = 80, .height = 24 });
    try testing.expectEqual(@as(u64, 1), h.currentId());
    try expectHas(&t, 0, ".x = 40", true);
    try testing.expect(s.dirty());

    try testing.expect(try s.undo());
    try testing.expectEqual(@as(u64, 0), h.currentId());
    try testing.expectEqual(8, s.controls.items[0].x);
    try expectHas(&t, 0, ".x = 40", false);
    try testing.expect(!s.dirty());
    try testing.expect(!s.canUndo());

    try testing.expect(try s.redo());
    try testing.expectEqual(40, s.controls.items[0].x);
    try testing.expectEqual(@as(u64, 1), h.currentId());
}

test "linked undo: a change of both of a C form's files is undone in both" {
    var t: Tied = undefined;
    try t.init(gpa, .c, &one_button);
    defer t.deinit();
    const s = &t.session;
    // a new control's row goes into the source, its name into the header
    _ = try s.add(.label, 8, 60);
    try expectHas(&t, 0, "T_LABEL1", true);
    try expectHas(&t, 1, "T_LABEL1", true);
    try testing.expectEqual(@as(u64, 1), t.buffers[0].history.currentId());
    try testing.expectEqual(@as(u64, 1), t.buffers[1].history.currentId());
    // a move changes the source alone
    try s.place(1, .{ .x = 30, .y = 60, .width = 80, .height = 24 });
    try testing.expectEqual(@as(u64, 2), t.buffers[0].history.currentId());
    try testing.expectEqual(@as(u64, 1), t.buffers[1].history.currentId());

    try testing.expect(try s.undo());
    try testing.expectEqual(@as(u64, 1), t.buffers[1].history.currentId());
    try testing.expect(try s.undo());
    try testing.expectEqual(@as(u64, 0), t.buffers[0].history.currentId());
    try testing.expectEqual(@as(u64, 0), t.buffers[1].history.currentId());
    try expectHas(&t, 1, "T_LABEL1", false);
    try testing.expectEqual(1, s.controls.items.len);
    try testing.expect(try s.redo());
    try expectHas(&t, 1, "T_LABEL1", true);
    try testing.expectEqual(2, s.controls.items.len);
}

test "linked undo: a file undone alone moves the designer, and its other half is named" {
    var t: Tied = undefined;
    try t.init(gpa, .c, &one_button);
    defer t.deinit();
    const s = &t.session;
    _ = try s.add(.label, 8, 60);
    const link = &(s.link orelse return error.TestNoLink);
    // the source's step is one half: the header goes back with it
    const p = link.partner(0, .undo) orelse return error.TestNoPartner;
    try testing.expectEqual(@as(usize, 1), p.part);
    try testing.expectEqual(@as(u64, 0), p.to);
    try testing.expect(try t.buffers[0].undo());
    // the files disagree: the designer is before its step, and says why it reads no form
    _ = try s.sync();
    try testing.expect(!s.canUndo());
    try testing.expect(s.canRedo());
    // the header's half is alone now: its undo and the source's redo name nothing
    try testing.expectEqual(null, link.partner(1, .undo));
    try testing.expectEqual(null, link.partner(0, .redo));
    // with both undone, a redo of either names the other's half
    try testing.expect(try t.buffers[1].undo());
    const r = link.partner(0, .redo) orelse return error.TestNoPartner;
    try testing.expectEqual(@as(usize, 1), r.part);
    try testing.expectEqual(@as(u64, 1), r.to);
    // the designer's redo makes both halves again
    try testing.expect(try s.redo());
    try testing.expectEqual(@as(u64, 1), t.buffers[0].history.currentId());
    try testing.expectEqual(2, s.controls.items.len);
    try testing.expectEqual(null, link.broken);
    // a move, in the source alone, has no other half
    try s.place(1, .{ .x = 30, .y = 60, .width = 80, .height = 24 });
    try testing.expectEqual(null, link.partner(0, .undo));
}

test "linked undo: a change after an undo starts a branch, and the old one stays" {
    var t: Tied = undefined;
    try t.init(gpa, .zig, &one_button);
    defer t.deinit();
    const s = &t.session;
    try s.place(0, .{ .x = 40, .y = 8, .width = 80, .height = 24 });
    try testing.expect(try s.undo());
    try s.setText(0, "Yes");
    try testing.expect(!s.canRedo());
    const h = &t.buffers[0].history;
    try testing.expectEqual(@as(u64, 2), h.currentId());
    try testing.expectEqual(@as(u64, 0), h.parentOf(2));
    // the move is still in the tree, a step the designer goes back to
    try s.goToStep(1);
    try testing.expectEqual(40, s.controls.items[0].x);
    try testing.expectEqualStrings("OK", s.controls.items[0].text);
    try s.goToStep(2);
    try testing.expectEqual(8, s.controls.items[0].x);
    try testing.expectEqualStrings("Yes", s.controls.items[0].text);
}

test "linked undo: text typed between builds on the designer's steps, which take it along" {
    var t: Tied = undefined;
    try t.init(gpa, .zig, &one_button);
    defer t.deinit();
    const s = &t.session;
    const b = &t.buffers[0];
    try s.place(0, .{ .x = 40, .y = 8, .width = 80, .height = 24 });
    // typed by hand: a comment at the end, and the button's text
    try b.replace(.{ .min = b.len(), .max = b.len() }, "// typed\n");
    const at = blk: {
        const all = try t.textOf(gpa, 0);
        defer gpa.free(all);
        break :blk std.mem.find(u8, all, "\"OK\"") orelse return error.TestNoText;
    };
    try b.replace(.{ .min = at + 1, .max = at + 3 }, "Go");
    try testing.expect(try s.sync());
    try testing.expectEqualStrings("Go", s.controls.items[0].text);
    // the designer is still at its move, and the next step builds on the typing
    try testing.expect(s.canUndo());
    try s.place(0, .{ .x = 60, .y = 8, .width = 80, .height = 24 });
    try testing.expect(try s.undo());
    try testing.expectEqual(40, s.controls.items[0].x);
    try testing.expectEqualStrings("Go", s.controls.items[0].text);
    try expectHas(&t, 0, "// typed", true);
    // undoing the move takes the typing after it along, onto a branch
    try testing.expect(try s.undo());
    try testing.expectEqual(8, s.controls.items[0].x);
    try testing.expectEqualStrings("OK", s.controls.items[0].text);
    try expectHas(&t, 0, "// typed", false);
}

test "linked undo: a text that gives no form refuses changes, and undo mends it" {
    var t: Tied = undefined;
    try t.init(gpa, .zig, &one_button);
    defer t.deinit();
    const s = &t.session;
    const b = &t.buffers[0];
    try s.place(0, .{ .x = 40, .y = 8, .width = 80, .height = 24 });
    try b.replace(.{ .min = 0, .max = 0 }, "}}}");
    try testing.expect(try s.sync());
    const link = &(s.link orelse return error.TestNoLink);
    try testing.expect(link.broken != null);
    try s.setText(0, "No");
    try testing.expect(s.refused != null);
    try testing.expectEqualStrings("OK", s.controls.items[0].text);
    // the designer's undo takes the broken text along
    try testing.expect(try s.undo());
    try testing.expectEqual(null, link.broken);
    try testing.expectEqual(8, s.controls.items[0].x);
}
