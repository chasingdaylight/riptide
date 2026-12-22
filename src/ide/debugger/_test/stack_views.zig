//! Tests: the Call Stack and Registers views from a made-up stop, a frame
//! clicked selecting it, going to its line and showing its registers
//! (#251).
// cspell:ignore vaddr

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const frames = @import("../frames.zig");
const stack_views = @import("../stack_views.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

fn has(f: *Fixture, string: []const u8) bool {
    const root = f.h.state.rootBox() orelse return false;
    return harness.findString(root, string) != null;
}

test "ide debugger: the Call Stack lists a stop's frames, a click selects one, Registers shows its own" {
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
    try f.frame.queue.push(stack_views.call_stack_name, .{ .panel = f.frame.tree.focused.id });
    try f.step();
    try f.step();
    try testing.expect(has(&f, "Nothing is stopped."));

    var regs: [3]frames.RegBlock = @splat(std.mem.zeroes(frames.RegBlock));
    regs[0].rip = 0x1010;
    regs[1].rip = 0x1010;
    regs[2].rip = 0x2020;
    regs[2].rsp = 0xabc0;
    const rows = [_]frames.Row{
        .{ .place = .{ .file = file, .line = 2, .procedure = "f", .module = "main.exe" }, .vaddr = 0x1010, .regs = regs[0], .inline_depth = 1 },
        .{ .place = .{ .file = file, .line = 5, .procedure = "main", .module = "main.exe" }, .vaddr = 0x1010, .regs = regs[1] },
        .{ .place = .{ .module = "kernel32.dll" }, .vaddr = 0x2020, .regs = regs[2] },
    };
    const d = &f.frame.debugger;
    d.stopped = .{ .thread = .{ .index = 1, .gen = 1 }, .process = .{ .index = 2, .gen = 1 }, .vaddr = 0x1010 };
    d.stack.rows = &rows;
    try f.step();
    try testing.expect(has(&f, "f [inlined]") and has(&f, "main") and has(&f, "???"));
    try testing.expect(has(&f, "main.c:2") and has(&f, "main.c:5") and has(&f, "kernel32.dll"));
    try testing.expect(has(&f, "0x2020"));

    // the second frame clicked: selected, its line gone to
    const t = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try f.click(.left, try a.print("##frame_{d}_1", .{t.id}));
    try testing.expectEqual(@as(usize, 1), d.stack.selected);
    const code = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expect(std.ascii.endsWithIgnoreCase(code.expr, "main.c"));
    const doc = f.frame.documents.find(code.expr) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(u64, 4), doc.buf.pointOf(doc.buf.primarySelection().cursor).row);

    // the third, with no line: selected, its registers shown
    try stack_views.select(&f.frame, a, 2);
    try testing.expectEqual(@as(usize, 2), d.stack.selected);
    try f.frame.queue.push(stack_views.registers_name, .{ .panel = f.frame.tree.focused.id });
    try f.step();
    try f.step();
    // the rows the small window has room for
    try testing.expect(has(&f, "rip") and has(&f, "rsp"));
    try testing.expect(has(&f, "0x0000000000002020") and has(&f, "0x000000000000abc0"));
    try testing.expectEqual(@as(u64, 0xabc0), stack_views.value(&regs[2], "rsp"));
    try testing.expectEqual(@as(u64, 0), stack_views.value(&regs[2], "nothing"));

    d.stack.rows = &.{};
    d.stopped = null;
}
