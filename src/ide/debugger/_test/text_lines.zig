//! Tests: a breakpoint stays on its line's text as its file is edited and
//! undone, and the project's file has its line in the saved text (#674);
//! one put in a text not saved; and the lines of a program built before
//! the edits, both ways.

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const documents = @import("../../documents.zig");
const margins = @import("../margins.zig");
const project = @import("../../../project/__root__.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

const source = "int main(void) {\n  int x = 1;\n  x += 2;\n  return x;\n}\n";

/// The project `tmp` open, with `main.c` in it and in a tab's document.
const Opened = struct {
    f: Fixture = undefined,
    p: *project.Project = undefined,
    path: []const u8 = "",

    fn init(self: *Opened, a: std.mem.Allocator, tmp: *testing.TmpDir) !void {
        try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.c", .data = source });
        try self.f.init();
        self.f.frame.io = testing.io;
        try self.f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
        try self.f.step();
        self.p = try self.f.frame.projects.get(testing.io);
        self.path = try self.p.pathOf(a, "main.c");
    }

    /// `main.c` in a tab.
    fn open(self: *Opened) !*documents.Document {
        try self.f.frame.queue.push("open", .{ .string = self.path });
        for (0..2) |_| try self.f.step();
        return self.f.frame.documents.find(self.path) orelse error.TestUnexpectedResult;
    }

    fn line(self: *const Opened, i: usize) u32 {
        return self.p.settings.debugging.breakpoints.items[i].line;
    }

    /// The breakpoints' places in the project's file.
    fn expectKept(self: *const Opened, a: std.mem.Allocator, tmp: *testing.TmpDir, want: []const []const u8) !void {
        _ = self;
        const text = try tmp.dir.readFileAlloc(testing.io, project.Settings.file_name, a, .limited(1 << 16));
        for (want) |w| if (std.mem.find(u8, text, w) == null) {
            std.debug.print("{s} is not in:\n{s}\n", .{ w, text });
            return error.TestUnexpectedResult;
        };
        try testing.expectEqual(want.len, std.mem.count(u8, text, "main.c:"));
    }
};

test "ide debugger lines: breakpoints stay on their text, and are saved with it" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var o: Opened = .{};
    try o.init(a, &tmp);
    defer o.f.deinit();
    const fr = &o.f.frame;

    // put while the file is not open; then two lines typed above it
    _ = try o.p.toggleBreakpoint(io, o.path, 3, 1);
    const d = try o.open();
    try testing.expectEqual(3, o.line(0));
    try d.buf.replace(.{ .min = 0, .max = 0 }, "// one\n// two\n");
    d.buf.closeStep();
    try testing.expectEqual(4, (try margins.marks(fr, a, o.path))[0].line);
    try testing.expectEqual(5, o.line(0));
    // the file's own line stands until the text is saved
    try o.p.saveSettings(io);
    try o.expectKept(a, &tmp, &.{"main.c:3:1"});

    // one put in the text not saved, on `return x;`
    _ = try o.p.toggleBreakpoint(io, o.path, 6, 1);
    try o.f.step();
    try testing.expectEqual(6, o.line(1));
    try o.expectKept(a, &tmp, &.{ "main.c:3:1", "main.c:4:1" });
    try fr.documents.save(io, d);
    try o.f.step();
    try o.expectKept(a, &tmp, &.{ "main.c:5:1", "main.c:6:1" });

    // Return at the line's text takes it down; its text taken out and typed
    // again is still its line
    const at = d.buf.lineStart(4) + 2;
    try d.buf.replace(.{ .min = at, .max = at }, "\n  ");
    d.buf.closeStep();
    try o.f.step();
    try testing.expectEqual(6, o.line(0));
    try testing.expectEqual(7, o.line(1));
    const text = d.buf.lineRange(5);
    try d.buf.replace(.{ .min = text.min, .max = text.max }, "  x *= 3;");
    d.buf.closeStep();
    try o.f.step();
    try testing.expectEqual(6, o.line(0));

    // closed with that not saved: the lines saved
    fr.documents.close(d);
    try o.f.step();
    try testing.expectEqual(5, o.line(0));
    try testing.expectEqual(6, o.line(1));
}

test "ide debugger lines: a line taken out and undone; one taken out of the list" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var o: Opened = .{};
    try o.init(a, &tmp);
    defer o.f.deinit();
    const fr = &o.f.frame;
    const d = try o.open();
    for ([_]u32{ 2, 3 }) |l| _ = try o.p.toggleBreakpoint(io, o.path, l, 1);
    try o.f.step();
    try d.buf.replace(.{ .min = d.buf.lineStart(1), .max = d.buf.lineStart(3) }, "");
    d.buf.closeStep();
    try o.f.step();
    try testing.expect(o.line(0) == 2 and o.line(1) == 2);
    try testing.expect(try d.buf.undo());
    try o.f.step();
    try testing.expect(o.line(0) == 2 and o.line(1) == 3);

    try o.p.removeEntry(io, .breakpoint, 0);
    try o.f.step();
    try testing.expectEqual(1, fr.debugger.lines.anchors.items.len);
    // its place edited by hand is where it is from then on
    try o.p.setEntryField(io, .breakpoint, 0, "source_location", "main.c:4:1");
    try o.f.step();
    try testing.expectEqual(4, o.line(0));
}

test "ide debugger lines: the text a program was built from, both ways" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var o: Opened = .{};
    try o.init(a, &tmp);
    defer o.f.deinit();
    const fr = &o.f.frame;
    const lines = &fr.debugger.lines;
    const d = try o.open();
    try lines.renew(fr);
    try d.buf.replace(.{ .min = d.buf.lineStart(2), .max = d.buf.lineStart(2) }, "  x -= 1;\n");
    d.buf.closeStep();
    try testing.expectEqual(3, try lines.toBuilt(fr, o.path, 4));
    try testing.expectEqual(4, try lines.toNow(fr, o.path, 3));
    try testing.expectEqual(2, try lines.toNow(fr, o.path, 2));
    // the line typed since stops at the next that was built
    try testing.expectEqual(3, try lines.toBuilt(fr, o.path, 3));
    // a save does not change what was built
    try fr.documents.save(io, d);
    try o.f.step();
    try testing.expectEqual(4, try lines.toNow(fr, o.path, 3));
    try testing.expectEqual(90, try lines.toNow(fr, o.path, 90));

    // the line a run goes to is shown where it is now
    try fr.debugger.setRunTo(o.path, 3);
    const shown = try margins.marks(fr, a, o.path);
    try testing.expect(shown.len == 1 and shown[0].kind == .run_to and shown[0].line == 3);
}
