//! Tests: an editor of a long buffer builds the rows in view alone, takes
//! typing while focused, scrolls by the wheel, goes to a line, puts the
//! cursor where it is clicked, and marks unusual characters and changed
//! lines.

const std = @import("std");
const text = @import("rstd").text;
const font = @import("rstd").rgl.font.cache;
const core = @import("../../core/__root__.zig");
const editor = @import("../__root__.zig");
const fonts = @import("../../core/_test/fonts.zig");
const harness = @import("../../core/_test/harness.zig");

const testing = std.testing;
const Buffer = text.Buffer;
const Harness = harness.Harness;

/// An editor in a window of 600 by 400 over a buffer of numbered lines.
pub const Fixture = struct {
    cache: font.Cache,
    h: Harness,
    buf: Buffer,
    st: editor.State = .{},
    code: font.Tag = undefined,
    folder: ?editor.Folder = null,
    unusual: ?editor.unusual.Marking = null,
    saved: ?*const text.Snapshot = null,
    wrap: bool = false,
    debug_marks: ?[]const editor.debug_margins.Mark = null,
    annotations: []const editor.Annotation = &.{},

    pub fn init(self: *Fixture, rows: usize) !void {
        self.st = .{};
        self.folder = null;
        self.unusual = null;
        self.saved = null;
        self.wrap = false;
        self.debug_marks = null;
        self.annotations = &.{};
        self.cache = .init(testing.allocator);
        errdefer self.cache.deinit();
        self.code = try fonts.open(&self.cache, fonts.consolas);
        var t: std.ArrayList(u8) = .empty;
        defer t.deinit(testing.allocator);
        for (0..rows) |i| try t.print(testing.allocator, "line {d}\n", .{i});
        self.buf = try .initText(testing.allocator, t.items);
        self.h = .init(&self.cache);
        self.h.size = .{ .x = 600, .y = 400 };
    }

    pub fn deinit(self: *Fixture) void {
        self.h.deinit();
        self.buf.deinit();
        self.cache.deinit();
    }

    pub fn frame(self: *Fixture, focused: bool) !editor.Result {
        const ui = try self.h.begin();
        _ = try ui.push(.font_size, 12);
        defer _ = ui.pop(.font_size);
        _ = try ui.push(.focus_active, if (focused) .none else .off);
        defer _ = ui.pop(.focus_active);
        _ = try ui.setNext(.fixed_width, 600);
        _ = try ui.setNext(.fixed_height, 400);
        _ = try ui.setNext(.child_layout_axis, .y);
        const host = try ui.buildBoxFromString(0, "host");
        _ = try ui.push(.parent, host);
        const r = try editor.build(ui, &self.buf, &self.st, .{ .x = 600, .y = 400 }, .{ .font = self.code, .font_size = 12, .folder = self.folder, .unusual = self.unusual, .saved = self.saved, .wrap = self.wrap, .debug_marks = self.debug_marks, .annotations = self.annotations }, "ed");
        _ = ui.pop(.parent);
        try self.h.end();
        return r;
    }

    /// How many boxes were built that draw their own: the lines, and the
    /// margin's dots.
    pub fn lineBoxes(self: *Fixture) usize {
        var n: usize = 0;
        const root = self.h.state.rootBox() orelse return 0;
        var it: ?*core.Box = root;
        while (it) |b| : (it = b.recDfPre(root).next) {
            if (b.custom_draw != null) n += 1;
        }
        return n;
    }
};

test "editor: only the rows in view are built, and typing edits while focused" {
    var fx: Fixture = undefined;
    try fx.init(100_000);
    defer fx.deinit();
    _ = try fx.frame(true);
    _ = try fx.frame(true);
    try testing.expect(fx.lineBoxes() < 40);
    try fx.h.push(.{ .kind = .text, .string = "x" });
    const r = try fx.frame(true);
    try testing.expect(r.edited);
    try testing.expectEqual(@as(u8, 'x'), fx.buf.byteAt(0));
    try fx.h.push(.{ .kind = .text, .string = "y" });
    _ = try fx.frame(false);
    try testing.expectEqual(@as(u8, 'l'), fx.buf.byteAt(1));
}

test "editor: going to a line puts the cursor there and the view on it" {
    var fx: Fixture = undefined;
    try fx.init(10_000);
    defer fx.deinit();
    _ = try fx.frame(true);
    fx.st.goto_line = 5000;
    _ = try fx.frame(true);
    try testing.expectEqual(fx.buf.lineStart(4999), fx.buf.primarySelection().cursor);
    try testing.expect(@abs(fx.st.scroll.y.idx - 4999) < 30);
}

test "editor: the wheel scrolls, and a click puts the cursor" {
    var fx: Fixture = undefined;
    try fx.init(1000);
    defer fx.deinit();
    _ = try fx.frame(true);
    _ = try fx.frame(true);
    try fx.h.moveMouse(300, 100);
    try fx.h.push(.{ .kind = .scroll, .delta_2f32 = .{ .x = 0, .y = 3 } });
    _ = try fx.frame(true);
    try testing.expect(fx.st.scroll.y.idx > 0);
    // settle, then click the start of a row's text
    for (0..30) |_| _ = try fx.frame(true);
    const row = fx.st.scroll.y.idx + 2;
    try fx.h.moveMouse(300, 100);
    try fx.h.press(.left);
    const r = try fx.frame(true);
    try fx.h.release(.left);
    _ = try fx.frame(true);
    try testing.expect(r.pressed);
    const c = fx.buf.primarySelection().cursor;
    try testing.expect(@abs(@as(i64, @intCast(fx.buf.lineOf(c))) - row) <= 3);
}

test "editor: unusual characters put a dot beside their line's number" {
    var fx: Fixture = undefined;
    try fx.init(20);
    defer fx.deinit();
    try fx.buf.replace(.{ .min = 0, .max = 0 }, "a\u{200b}b ");
    _ = try fx.frame(false);
    _ = try fx.frame(false);
    const plain = fx.lineBoxes();
    fx.unusual = .all;
    _ = try fx.frame(false);
    try testing.expectEqual(plain + 1, fx.lineBoxes());
    // the tint is drawn under the text, on that line only
    var under: usize = 0;
    const root = fx.h.state.rootBox() orelse return error.NoBoxes;
    var it: ?*core.Box = root;
    while (it) |b| : (it = b.recDfPre(root).next) under += @intFromBool(b.custom_underdraw != null);
    try testing.expectEqual(@as(usize, 1), under);
}

test "editor: which unusual characters are marked, by where they are" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // an accented letter, a zero-width space and a Cyrillic a, in code and in a string
    const line = "\u{e9}\u{200b}p\u{430} \"\u{e9}\u{200b}p\u{430}\"";
    const string: text.Range = .{ .min = 109, .max = 119 };
    for ([_]editor.unusual.Marking{ .all, .relaxed, .misleading }, [_][]const usize{ &.{ 0, 2, 6, 10, 12, 16 }, &.{ 0, 2, 6, 12 }, &.{ 2, 6, 12, 16 } }) |marking, want| {
        const got = try editor.unusual.marks(a, marking, line, 100, &.{ .{ .min = 90, .max = 95 }, string });
        try testing.expectEqual(want.len, got.len);
        for (want, got) |w, g| try testing.expectEqual(w, g.min);
    }
}

test "editor: a line changed since the text was saved has a bar beside its number" {
    var fx: Fixture = undefined;
    try fx.init(20);
    defer fx.deinit();
    var saved: text.Snapshot = try .original(testing.allocator, &fx.buf);
    defer saved.deinit(testing.allocator);
    fx.saved = &saved;
    _ = try fx.frame(false);
    _ = try fx.frame(false);
    const plain = fx.lineBoxes();
    try fx.buf.replace(.{ .min = 3, .max = 3 }, "x");
    _ = try fx.frame(false);
    try testing.expectEqual(plain + 1, fx.lineBoxes());
}
