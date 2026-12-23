//! Tests: the debugger through a debug adapter (#261), the fake one
//! `zig build test` builds, named by the project's `debug_adapter`: Run
//! stops at a breakpoint, its line said, the call stack, locals with a
//! struct's members, registers, threads and a watch in the views' rows,
//! then runs to the program's end; an adapter that ends early is said and
//! the session let go.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("../../_test/frame.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const follow = @import("../hover/follow.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const watch_views = @import("../watch/views.zig");
const watch_rows = @import("../watch/text_rows.zig");
const Settings = @import("../../../project/Settings.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;

/// Steps until `cond` holds, for ten seconds at most.
fn stepUntil(f: *Fixture, comptime cond: fn (*Fixture) bool) !void {
    for (0..1000) |_| {
        try f.step();
        if (cond(f)) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn stopped(f: *Fixture) bool {
    const d = &f.frame.debugger;
    const s = d.stopped orelse return false;
    return s.place != null and !d.place_new and d.stack.done;
}

fn begun(f: *Fixture) bool {
    return f.frame.debugger.dap.session != null;
}

fn ended(f: *Fixture) bool {
    return !f.frame.debugger.active() and f.frame.debugger.dap.session == null;
}

/// The rows of `query`, opened two levels deep, once the row of `name`
/// says `want`.
fn rowsWhen(f: *Fixture, a: std.mem.Allocator, view: *eval.viz.View, query: []const u8, name: []const u8, want: []const u8) ![]watch_rows.Row {
    const ev = &f.frame.debugger.tables.evaluator;
    defer ev.release();
    for (0..1000) |_| {
        try f.step();
        ev.invalidate();
        const c = try ev.scope(0, watch_views.inputOf(&f.frame));
        const got = try watch_rows.opened(c, a, view, &ev.rules, query, 2, 100);
        if (watch_rows.find(got.rows, name)) |r| if (std.mem.eql(u8, r.value, want)) return got.rows;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

/// A project in `tmp` whose adapter is the fake one, its target given
/// `arguments`, with a breakpoint at line 12 of its `main.c`; its folder.
fn project(f: *Fixture, tmp: *testing.TmpDir, a: std.mem.Allocator, arguments: []const u8) ![]const u8 {
    const io = testing.io;
    const cwd = try std.process.currentPathAlloc(io, a);
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const abs = try Io.Dir.path.resolveAlloc(a, &.{ cwd, root });
    std.mem.replaceScalar(u8, abs, '\\', '/');
    const adapter = try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_dap_exe });
    std.mem.replaceScalar(u8, adapter, '\\', '/');
    var lines: std.ArrayList(u8) = .empty;
    for (1..21) |i| try lines.appendSlice(a, try a.print("int line{d};\n", .{i}));
    try tmp.dir.writeFile(io, .{ .sub_path = "main.c", .data = lines.items });
    const settings = try a.print("debug_adapter: \"{s}\"\ntarget: {{ executable: \"prog.exe\", arguments: \"{s}\", enabled: 1 }}\nbreakpoint: {{ source_location: \"{s}/main.c:12\" }}\n", .{ adapter, arguments, abs });
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = settings });
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    return root;
}

test "ide debugger: through a debug adapter, Run stops at a breakpoint, the views show it, and it runs to the end" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    _ = try project(&f, &tmp, a, "");
    try (try f.frame.projects.get(io)).setWatch(io, 0, "x + 1");

    try f.frame.queue.push("run", .{});
    try stepUntil(&f, stopped);
    const d = &f.frame.debugger;
    try testing.expectEqualStrings("Stopped at a breakpoint at main.c:12", f.frame.status);
    try testing.expectEqual(@as(usize, 2), d.stack.rows.len);
    try testing.expectEqualStrings("main", d.stack.rows[0].place.procedure);
    try testing.expectEqual(@as(u64, 0x140001010), d.stack.rows[0].vaddr);
    const p = if (f.frame.projects.current) |*pr| pr else return error.TestUnexpectedResult;
    try testing.expectEqual(@as(u64, 1), p.settings.debugging.breakpoints.items[0].hit_count);

    var view: eval.viz.View = .init(testing.allocator);
    defer view.deinit();
    // the locals, a struct's members asked for as it is opened
    const locals = try rowsWhen(&f, a, &view, "query:locals", "y", "2");
    const x = watch_rows.find(locals, "x") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("3", x.value);
    try testing.expectEqualStrings("int", x.type);
    try testing.expect(!x.can_expand);
    const pt = watch_rows.find(locals, "p") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("{x=1, y=2}", pt.value);
    try testing.expect(pt.can_expand);
    // the watch, the registers, the frames and the threads
    _ = try rowsWhen(&f, a, &view, "query:watches", "x + 1", "4");
    _ = try rowsWhen(&f, a, &view, "query:registers", "rip", "0x140001010");
    {
        const ev = &d.tables.evaluator;
        defer ev.release();
        ev.invalidate();
        const c = try ev.scope(0, watch_views.inputOf(&f.frame));
        const frames = try watch_rows.of(c, a, &view, &ev.rules, "query:call_stack");
        try testing.expectEqual(@as(usize, 2), frames.len);
        try testing.expectEqualStrings("main", frames[0].value);
        try testing.expectEqualStrings("start", frames[1].value);
        var fresh: eval.viz.View = .init(testing.allocator);
        defer fresh.deinit();
        const threads = try watch_rows.of(c, a, &fresh, &ev.rules, "query:threads");
        try testing.expectEqual(@as(usize, 2), threads.len);
    }

    // on to the end: what it wrote, its exit code, the session let go
    try f.frame.queue.push("run", .{});
    try stepUntil(&f, ended);
    try testing.expectEqualStrings("The program exited with code 3", f.frame.status);
    try testing.expect(std.mem.find(u8, d.output.items, "bye") != null);
}

/// Steps until the stop is at line `line`.
fn atLine(f: *Fixture, line: u32) !void {
    for (0..1000) |_| {
        try f.step();
        if (stopped(f)) if (f.frame.debugger.stack.selectedRow()) |r| if (r.place.line == line) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn has(f: *Fixture, string: []const u8) bool {
    const root = f.h.state.rootBox() orelse return false;
    return harness.findString(root, string) != null;
}

test "ide debugger: through a debug adapter, a value edited, the value hover, Run To Line and Set Next Statement" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    _ = try project(&f, &tmp, a, "");
    const main = try Io.Dir.path.resolveAlloc(a, &.{ try std.process.currentPathAlloc(testing.io, a), ".zig-cache", "tmp", &tmp.sub_path, "main.c" });
    try (try f.frame.projects.get(testing.io)).setWatch(testing.io, 0, "x");
    try f.frame.queue.push("run", .{});
    try atLine(&f, 12);

    // the value of a watch, edited in the Watch view, is the debuggee's;
    // the watch stays
    try f.frame.queue.push(watch_views.watch_name, .{ .panel = f.frame.tree.focused.id });
    for (0..1000) |_| {
        try f.step();
        if (has(&f, "3")) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try f.key(.down, 0);
    try f.key(.right, 0);
    try f.key(.@"return", 0);
    try f.typeText("41");
    try f.key(.@"return", 0);
    for (0..1000) |_| {
        try f.step();
        if (has(&f, "41")) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    const p = if (f.frame.projects.current) |*pr| pr else return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 1), p.settings.debugging.watches.items.len);
    try testing.expectEqualStrings("x", p.settings.debugging.watches.items[0]);

    // the mouse rests on an expression only the adapter evaluates
    const h = &f.frame.debugger.tables.hover;
    for (0..1000) |_| {
        if (try follow.dapQuery(&f.frame, a, "x + 1")) |_| try h.set(f.h.now_us, false, .{ .x = 20, .y = 40 }, "x + 1");
        try f.step();
        if (h.shown) break;
        try testing.io.sleep(.fromMilliseconds(5), .awake);
    } else return error.TestTimedOut;
    try testing.expect(has(&f, "42"));
    h.clear();

    // the line given for one run, then no more
    try f.frame.queue.push("run_to_line", .{ .string = try a.print("{s}:15", .{main}) });
    try atLine(&f, 15);
    try testing.expectEqual(@as(u32, 0), f.frame.debugger.run_to_line);
    try f.frame.queue.push("set_next_statement", .{ .string = try a.print("{s}:14", .{main}) });
    try atLine(&f, 14);
    try f.frame.queue.push("run", .{});
    try stepUntil(&f, ended);
    try testing.expectEqualStrings("The program exited with code 3", f.frame.status);
}

test "ide debugger: a debug adapter that ends before the program is said, and let go" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    _ = try project(&f, &tmp, arena.allocator(), "--crash");
    try f.frame.queue.push("run", .{});
    try stepUntil(&f, begun);
    try stepUntil(&f, ended);
    try testing.expectEqualStrings("The debug adapter exited with code 0 before the program ended", f.frame.status);
    try testing.expect(f.frame.debugger.stopped == null);
}
