//! Tests: the Call Stack and Registers tables from a made-up stop, a frame
//! taken with Return selecting it, marking it, going to its line and
//! showing its registers (#251).
// cspell:ignore vaddr

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const Evaluator = @import("../Evaluator.zig");
const frames = @import("../frames.zig");
const icons = @import("../../../ui/icons/__root__.zig");
const views = @import("../watch/views.zig");
const watch_rows = @import("../watch/text_rows.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

fn has(f: *Fixture, string: []const u8) bool {
    const root = f.h.state.rootBox() orelse return false;
    return harness.findString(root, string) != null;
}

/// A stop in `file`'s `f`, inlined into `main`, called from a module with
/// no debug info.
const Stop = struct {
    regs: [3]frames.RegBlock,
    rows: [3]frames.Row,

    fn init(self: *Stop, file: []const u8) void {
        self.regs = @splat(std.mem.zeroes(frames.RegBlock));
        self.regs[0].rip = 0x1010;
        self.regs[1].rip = 0x1010;
        self.regs[2].rip = 0x2020;
        self.regs[2].rsp = 0xabc0;
        self.rows = .{
            .{ .place = .{ .file = file, .line = 2, .procedure = "f", .module = "main.exe" }, .vaddr = 0x1010, .regs = self.regs[0], .inline_depth = 1 },
            .{ .place = .{ .file = file, .line = 5, .procedure = "main", .module = "main.exe" }, .vaddr = 0x1010, .regs = self.regs[1] },
            .{ .place = .{ .module = "kernel32.dll" }, .vaddr = 0x2020, .regs = self.regs[2] },
        };
    }
};

test "ide debugger: the call stack's rows are its frames, each an address and a module" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var stop: Stop = undefined;
    stop.init("main.c");
    var ev: Evaluator = .init(testing.allocator);
    defer ev.deinit();
    const c = try ev.scope(1, .{ .thread = .{ .index = 1, .gen = 1 }, .regs = stop.regs[0], .frames = &stop.rows });
    var view: eval.viz.View = .init(testing.allocator);
    defer view.deinit();

    const rows = try watch_rows.of(c, a, &view, &ev.rules, "query:call_stack");
    try testing.expectEqual(@as(usize, 3), rows.len);
    for (rows, 0..) |r, i| {
        try testing.expectEqual(@as(?u64, i), r.frame);
        try testing.expect(!r.can_expand and !r.is_error);
    }
    // no debug info: the function is not known, the address is
    try testing.expectEqualStrings("??? (0x1010)", rows[0].value);
    try testing.expect(std.mem.find(u8, rows[2].value, "0x2020") != null);
    try testing.expectEqualStrings("main.exe", rows[1].third);
    try testing.expectEqualStrings("kernel32.dll", rows[2].third);

    // past the frames, nothing; with nothing stopped, no rows
    try testing.expect((try eval.bundles.evalFromString(c, "query:call_stack[3].address")).msgs.max_kind != .null);
    _ = try ev.scope(2, .{});
    try testing.expectEqual(@as(usize, 0), (try watch_rows.of(c, a, &view, &ev.rules, "query:call_stack")).len);
}

test "ide debugger: a frame taken in the Call Stack is selected and marked, Registers shows its own" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = "main.c", .data = "int f(void) {\n  return 1;\n}\nint main(void) {\n  return f();\n}\n" });
    const cwd = try std.process.currentPathAlloc(io, a);
    const file = try std.Io.Dir.path.resolveAlloc(a, &.{ cwd, ".zig-cache", "tmp", &tmp.sub_path, "main.c" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push(views.call_stack_name, .{ .panel = f.frame.tree.focused.id });
    try f.step();
    try f.step();
    try testing.expect(has(&f, "Nothing is stopped."));

    var stop: Stop = undefined;
    stop.init(file);
    const d = &f.frame.debugger;
    d.stopped = .{ .thread = .{ .index = 1, .gen = 1 }, .process = .{ .index = 2, .gen = 1 }, .vaddr = 0x1010 };
    d.stack.rows = &stop.rows;
    defer {
        d.stack.rows = &.{};
        d.stopped = null;
    }
    try f.step();
    try f.step();
    try testing.expect(has(&f, "main.exe") and has(&f, "kernel32.dll"));
    // the first frame is the one selected, marked
    try testing.expect(has(&f, icons.text(.right_arrow)));

    // the second frame taken with Down and Return: selected, its line gone to
    try f.key(.down, 0);
    try f.key(.down, 0);
    try f.key(.@"return", 0);
    try testing.expectEqual(@as(usize, 1), d.stack.selected);
    const code = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(std.ascii.endsWithIgnoreCase(code.expr, "main.c"));
    const doc = f.frame.documents.find(code.expr) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(u64, 4), doc.buf.pointOf(doc.buf.primarySelection().cursor).row);

    // the third, with no line: selected, its registers shown
    try views.select(&f.frame, a, 2);
    try testing.expectEqual(@as(usize, 2), d.stack.selected);
    try f.frame.queue.push(views.registers_name, .{ .panel = f.frame.tree.focused.id });
    try f.step();
    try f.step();
    // the rows the small window has room for
    try testing.expect(has(&f, "reg:rsp"));
    try testing.expect(has(&f, "0xabc0"));
}
