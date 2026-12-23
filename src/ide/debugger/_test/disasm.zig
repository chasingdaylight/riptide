//! Tests: the Disassembly view's lines and marks laid out from made-up
//! code, its buffers kept and let go, and the view on a C program stopped
//! at a breakpoint, following its thread and stepping by instructions
//! while it has the focus (#256); Go To Address, and a line breakpoint's
//! addresses for the margin (#427).
// cspell:ignore vaddr debuggee rdis
const std = @import("std");
const build_options = @import("build_options");
const rstd = @import("rstd");
const debug = @import("../../../debug/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const dbg_test = @import("debugger.zig");
const engine_harness = @import("../../../debug/engine/_test/harness.zig");
const frame_test = @import("../../_test/frame.zig");
const layout = @import("../disasm/layout.zig");
const view = @import("../disasm/view.zig");
const Engine = @import("../Engine.zig");
const Settings = @import("../../../project/Settings.zig");
const Store = @import("../disasm/Store.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const Job = rstd.windows.job.Job;

/// push rbp; mov rbp, rsp; call (the next instruction); nop; ret
const code = [_]u8{ 0x55, 0x48, 0x89, 0xe5, 0xe8, 0x00, 0x00, 0x00, 0x00, 0x90, 0xc3 };
const at = 0x140001000;

test "ide debugger disasm: lines and marks laid out from made-up code" {
    var info = try debug.disasm.text.fromCode(testing.allocator, .{ .vaddr = at, .style_flags = .{ .addresses = true } }, &code, .{});
    defer info.deinit(testing.allocator);
    const range = layout.around(at + 4, code.len);
    try testing.expectEqual(layout.Range{ .min = at, .max = at + code.len }, range);
    try testing.expectEqual(@as(usize, 5), info.lines.len);
    try testing.expect(std.mem.find(u8, info.lineText(2), "call") != null);
    // an address inside an instruction is its line; a line's address is its instruction's
    try testing.expectEqual(@as(?u64, 1), layout.lineOf(&info, range, at + 2));
    try testing.expectEqual(@as(?u64, null), layout.lineOf(&info, range, at + code.len));
    try testing.expectEqual(@as(u64, at + 9), layout.vaddrOf(&info, range, 3));

    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const threads = [_]layout.Thread{ .{ .vaddr = at + 4, .id = 7, .selected = true }, .{ .vaddr = 0x150000000, .id = 8 } };
    const bps = [_]layout.Breakpoint{.{ .vaddr = at + 9, .id = 1, .disabled = true }};
    const marks = try layout.marks(arena.allocator(), &info, range, .{ .threads = &threads, .breakpoints = &bps, .run_to = at + 10 });
    try testing.expectEqual(@as(usize, 3), marks.len);
    try testing.expectEqual(@as(u64, 3), marks[0].line);
    try testing.expect(marks[0].kind == .breakpoint and marks[0].disabled);
    try testing.expectEqual(@as(u64, 2), marks[1].line);
    try testing.expect(marks[1].kind == .thread and marks[1].selected and marks[1].id == 7);
    try testing.expectEqual(@as(u64, 4), marks[2].line);
    try testing.expect(marks[2].kind == .run_to);
}

test "ide debugger disasm: a tab's buffer is made again when its text changes, and goes when not built" {
    var store: Store = .init(testing.allocator);
    defer store.deinit();
    var one = try debug.disasm.text.fromCode(testing.allocator, .{ .vaddr = at }, &code, .{});
    defer one.deinit(testing.allocator);
    var two = try debug.disasm.text.fromCode(testing.allocator, .{ .vaddr = at, .style_flags = .{ .addresses = true } }, &code, .{});
    defer two.deinit(testing.allocator);
    store.begin(1);
    try testing.expect((try store.tab(5, &one)).made);
    try testing.expect(!(try store.tab(5, &one)).made);
    const again = try store.tab(5, &two);
    try testing.expect(again.made);
    try testing.expectEqualStrings(two.text, again.entry.buf.original);
    store.begin(2 + store.evict_after);
    try testing.expectEqual(@as(u32, 0), store.tabs.count());
}

/// The address the bottom bar is to show.
var want_bar: [64]u8 = undefined;
var want_len: usize = 0;
var after_msg: debug.engine.MsgId = 0;

fn barShows(f: *Fixture) bool {
    const root = f.h.state.rootBox() orelse return false;
    var it: ?*ui.core.Box = root;
    while (it) |b| : (it = b.recDfPre(root).next) {
        if (std.mem.startsWith(u8, b.string, want_bar[0..want_len])) return true;
    }
    return false;
}

fn stoppedAtBreakpoint(f: *Fixture) bool {
    const ls = f.frame.debugger.last_stop orelse return false;
    const s = f.frame.debugger.stopped orelse return false;
    return ls.cause == .user_breakpoint and s.place != null and !f.frame.debugger.place_new;
}

fn stepped(f: *Fixture) bool {
    const d = &f.frame.debugger;
    const ls = d.last_stop orelse return false;
    if (ls.msg_id <= after_msg or ls.cause != .finished) return false;
    const s = d.stopped orelse return false;
    return s.place != null and !d.place_new;
}

fn settled(f: *Fixture) bool {
    return !f.h.state.animating();
}

fn ended(f: *Fixture) bool {
    return !f.frame.debugger.active();
}

fn expectBar(f: *Fixture, woke: *Io.Event, vaddr: u64) !void {
    want_len = (try std.fmt.bufPrint(&want_bar, "Address: 0x{x},", .{vaddr})).len;
    try dbg_test.stepUntil(f, woke, barShows);
}

test "ide debugger disasm: a C program's code at its stop, followed and stepped by instructions" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cwd = try std.process.currentPathAlloc(io, a);
    const src = try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.debuggee_c_src });
    std.mem.replaceScalar(u8, src, '\\', '/');
    const exe = try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.debuggee_c_exe });
    std.mem.replaceScalar(u8, exe, '\\', '/');
    const call = try engine_harness.markedLine(build_options.debuggee_c_src, "middle_call");
    const settings = try a.print("target: {{ executable: \"{s}\", enabled: 1 }}\nbreakpoint: {{ source_location: \"{s}:{d}\" }}\n", .{ exe, src, call });
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = settings });

    const job: Job = try .create();
    defer job.close();
    var dog: dbg_test.Watchdog = .{ .job = job };
    dog.thread = try std.Thread.spawn(.{}, dbg_test.Watchdog.watch, .{&dog});
    defer dog.end();
    var woke: Io.Event = .unset;

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    f.frame.debugger.engine = try Engine.start(testing.allocator, io, .{
        .converter = &.{build_options.converter_exe},
        .rdis_dir = try a.print("{s}/rdis", .{root}),
        .job = job.handle,
        .wake = dbg_test.wakeTest,
        .wake_ctx = &woke,
    });
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try f.frame.queue.push("run", .{});
    try dbg_test.stepUntil(&f, &woke, stoppedAtBreakpoint);
    const d = &f.frame.debugger;
    const rip = (d.stopped orelse return error.TestUnexpectedResult).vaddr;

    // the view opened goes to the stop, with the call's source line and its callee's name
    try f.frame.queue.push(view.name, .{ .panel = f.frame.tree.focused.id });
    try expectBar(&f, &woke, rip);
    try testing.expectEqual(@as(u32, 1), d.disasm.tabs.count());
    var it = d.disasm.tabs.valueIterator();
    const shown = (it.next() orelse return error.TestUnexpectedResult).buf.original;
    try testing.expect(std.mem.find(u8, shown, "(deb_inner)") != null);
    try testing.expect(std.mem.find(u8, shown, "> ") != null);
    try testing.expect(std.mem.find(u8, shown, try a.print("0x{x:0>16}", .{rip})) != null);
    try testing.expect(d.prefer_disasm);
    // once read, the view asks for no more frames
    try dbg_test.stepUntil(&f, &woke, settled);

    // F10 with the view focused steps one instruction, and the view follows
    after_msg = d.next_msg_id - 1;
    try f.frame.queue.push("step_over", .{});
    try dbg_test.stepUntil(&f, &woke, stepped);
    const next = (d.stopped orelse return error.TestUnexpectedResult).vaddr;
    try testing.expect(next > rip and next - rip <= 15);
    try expectBar(&f, &woke, next);

    // the breakpoint's line has the stop among its addresses, for the margin's mark
    const e = if (d.engine) |*e| e else return error.TestUnexpectedResult;
    const process = (d.stopped orelse return error.TestUnexpectedResult).process;
    const addrs = try debug.engine.resolve.lineAddresses(e.ctrl, a, process, rip, src, call);
    var has_rip = false;
    for (addrs) |v| has_rip = has_rip or v == rip;
    try testing.expect(has_rip);

    // Go To Address puts the cursor on the address
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try f.frame.queue.push("goto_address", .{ .tab = tab.id, .string = try a.print("0x{x}", .{rip}) });
    try expectBar(&f, &woke, rip);

    try f.frame.queue.push("kill_all", .{});
    try dbg_test.stepUntil(&f, &woke, ended);
}
