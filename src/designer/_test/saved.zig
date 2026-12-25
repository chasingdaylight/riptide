//! Tests: a design made from its data, on buffers made from theirs, is the
//! same design: its undo tree in both files, its selection and the pages
//! shown; one whose text gives no form keeps the form last read; steps that
//! are not of the files' histories are refused.

const std = @import("std");
const text = @import("rstd").text;

const Design = @import("../Design.zig");
const Form = @import("../../form/Form.zig");
const Saved = @import("../Saved.zig");
const files = @import("../../code/files.zig");

const testing = std.testing;
const gpa = testing.allocator;

const form: Form = .{ .title = "Main", .prefix = "T_", .controls = &.{
    .{ .kind = .button, .name = "T_OK", .text = "OK", .x = 8, .y = 8, .width = 80, .height = 24 },
    .{ .kind = .tabs, .name = "T_TABS", .pages = &.{ "One", "Two" }, .x = 8, .y = 40, .width = 200, .height = 120 },
} };

/// A design with the buffers of a C form's two files.
const Pair = struct {
    buffers: [2]text.Buffer,
    design: Design,

    /// `self` must not move afterward.
    fn init(self: *Pair) !void {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const where = try files.paths(arena, "t.form.c");
        const texts = (try files.update(arena, &try files.new(arena, &where), &form)).texts;
        self.buffers = .{ try .initText(gpa, texts[0]), try .initText(gpa, texts[1]) };
        self.design = switch (try Design.open(gpa, "t.form.c", self.ends())) {
            .design => |d| d,
            .failed => return error.Unreadable,
        };
    }

    /// `self` made from `other`'s data.
    fn from(self: *Pair, arena: std.mem.Allocator, other: *Pair) !void {
        for (&self.buffers, &other.buffers) |*to, *b| to.* = try (try text.Saved.take(arena, b)).make(gpa);
        const saved = try Saved.take(arena, &other.design) orelse return error.TestUnexpectedResult;
        self.design = try saved.make(gpa, self.ends());
    }

    fn ends(self: *Pair) [2]?*text.Buffer {
        return .{ &self.buffers[0], &self.buffers[1] };
    }

    fn deinit(self: *Pair) void {
        self.design.deinit();
        for (&self.buffers) |*b| b.deinit();
    }
};

fn expectSame(a: *Pair, b: *Pair) !void {
    for (&a.buffers, &b.buffers) |*x, *y| {
        const s = try x.slice(gpa, .{ .max = x.len() });
        defer gpa.free(s);
        const t = try y.slice(gpa, .{ .max = y.len() });
        defer gpa.free(t);
        try testing.expectEqualStrings(s, t);
    }
    const s = &a.design.session;
    const t = &b.design.session;
    try testing.expectEqual(s.controls.items.len, t.controls.items.len);
    for (s.controls.items, t.controls.items) |x, y| {
        try testing.expectEqualStrings(x.name, y.name);
        try testing.expectEqual(x.x, y.x);
    }
    try testing.expectEqualSlices(usize, s.selection.items.items, t.selection.items.items);
    try testing.expectEqual(s.canUndo(), t.canUndo());
    try testing.expectEqual(s.canRedo(), t.canRedo());
    try testing.expectEqual(s.dirty(), t.dirty());
}

test "designer saved: the undo tree, the selection, the page shown and the tool" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var a: Pair = undefined;
    try a.init();
    defer a.deinit();
    const s = &a.design.session;
    try s.showPage(1, 2);
    try s.place(0, .{ .x = 40, .y = 8, .width = 80, .height = 24 }); // 1, one file
    _ = try s.add(.label, 240, 20); // 2, both files
    try testing.expect(try s.undo());
    try s.place(0, .{ .x = 60, .y = 8, .width = 80, .height = 24 }); // 3, beside 2
    try s.select(&.{ 1, 0 });
    a.design.tool = .checkbox;

    var b: Pair = undefined;
    try b.from(arena, &a);
    defer b.deinit();
    try expectSame(&a, &b);
    try testing.expectEqual(@as(u16, 2), b.design.session.shownPage(1));
    try testing.expectEqual(.checkbox, b.design.tool);
    const t = &b.design.session;
    for (0..4) |from| for (0..4) |to| {
        for ([_]u32{ @intCast(from), @intCast(to) }) |n| {
            try s.goToStep(n);
            try t.goToStep(n);
            try expectSame(&a, &b);
        }
        try testing.expectEqual(try s.undo(), try t.undo());
        try expectSame(&a, &b);
        try testing.expectEqual(try s.redo(), try t.redo());
        try expectSame(&a, &b);
    };
    // it goes on as a design does
    try t.place(0, .{ .x = 90, .y = 8, .width = 80, .height = 24 });
    try testing.expect(try t.undo() and t.canRedo());
    try testing.expectEqual(s.controls.items[0].x, t.controls.items[0].x);
}

test "designer saved: a form whose text is broken is as last read, and mended by undo" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var a: Pair = undefined;
    try a.init();
    defer a.deinit();
    try a.design.session.place(0, .{ .x = 40, .y = 8, .width = 80, .height = 24 });
    const at = std.mem.find(u8, try a.buffers[0].slice(arena, .{ .max = a.buffers[0].len() }), "T_OK") orelse return error.TestUnexpectedResult;
    try a.buffers[0].replace(.{ .min = at, .max = at + 4 }, "{{{");
    try a.design.sync();
    try testing.expect(try a.design.broken(arena) != null);

    var b: Pair = undefined;
    try b.from(arena, &a);
    defer b.deinit();
    try testing.expect(try b.design.broken(arena) != null);
    try testing.expectEqual(40, b.design.session.controls.items[0].x);
    try testing.expect(try b.buffers[0].undo());
    try b.design.sync();
    try testing.expect(try b.design.broken(arena) == null);
    try testing.expect(try b.design.session.undo());
    try testing.expectEqual(8, b.design.session.controls.items[0].x);
}

test "designer saved: steps that are of no history are refused" {
    var a: Pair = undefined;
    try a.init();
    defer a.deinit();
    const Step = Saved.Step;
    const file = "t.form.c";
    for ([_]Saved{
        .{ .file = file, .steps = &.{Step{ .files = .{ 1, 0 } }} },
        .{ .file = file, .steps = &.{Step{ .parent = 1 }} },
        .{ .file = file, .steps = &.{Step{ .last_child = 1 }} },
        .{ .file = file, .root_child = 1 },
        .{ .file = file, .opened = .{ 0, 1 } },
        .{ .file = "t.txt" },
        .{ .file = file, .last_read = .{ "no form", "" } },
    }) |s| try testing.expectError(error.BadSaved, s.make(gpa, a.ends()));
}

fn madeAndFreed(allocator: std.mem.Allocator, saved: *const Saved, buffers: [2]?*text.Buffer) !void {
    var d = try saved.make(allocator, buffers);
    d.deinit();
}

test "designer saved: memory running out leaves nothing behind" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    var a: Pair = undefined;
    try a.init();
    defer a.deinit();
    try a.design.session.place(0, .{ .x = 40, .y = 8, .width = 80, .height = 24 });
    const saved = try Saved.take(arena_state.allocator(), &a.design) orelse return error.TestUnexpectedResult;
    try testing.checkAllAllocationFailures(gpa, madeAndFreed, .{ &saved, a.ends() });
}
