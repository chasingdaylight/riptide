//! Tests: the Threads, Processes, Modules, Breakpoints and Targets tables
//! from made-up engine state and settings, and a breakpoint disabled from
//! its row (#254).

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const debug = @import("../../../debug/__root__.zig");
const project = @import("../../../project/__root__.zig");
const Evaluator = @import("../Evaluator.zig");
const cells = @import("../watch/cells.zig");
const frames = @import("../frames.zig");
const snapshot = @import("../snapshot.zig");
const table = @import("../watch/table.zig");
const titles = @import("../titles.zig");
const ui = @import("../../../ui/__root__.zig");
const views = @import("../watch/views.zig");
const watch_rows = @import("../watch/text_rows.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const Handle = debug.engine.Handle;

const proc: Handle = .{ .index = 1, .gen = 1 };
const main_thread: Handle = .{ .index = 2, .gen = 1 };
const worker: Handle = .{ .index = 3, .gen = 1 };
const exe: Handle = .{ .index = 4, .gen = 1 };

const entities = [_]snapshot.Entity{
    .{ .schema = .process, .handle = proc, .process = proc, .os_id = 4242, .name = "C:\\work\\main.exe" },
    .{ .schema = .thread, .handle = main_thread, .process = proc, .os_id = 100, .name = "main_thread" },
    .{ .schema = .thread, .handle = worker, .process = proc, .os_id = 101, .name = "", .frozen = true },
    .{ .schema = .module, .handle = exe, .process = proc, .name = "C:\\work\\main.exe", .dbg_path = "C:\\work\\main.pdb", .vaddr_range = .{ 0x140000000, 0x140010000 }, .dbg_state = .loaded },
};

test "ide debugger lists: threads, processes and modules from the engine's entities" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ev: Evaluator = .init(testing.allocator);
    defer ev.deinit();
    var regs = std.mem.zeroes(frames.RegBlock);
    regs.rip = 0x140001000;
    const c = try ev.scope(1, .{ .thread = main_thread, .process = proc, .regs = regs, .entities = &entities });
    var view: eval.viz.View = .init(testing.allocator);
    defer view.deinit();

    // the selected thread marked; the one without a name, frozen
    const threads = try watch_rows.of(c, a, &view, &ev.rules, "query:threads");
    try testing.expectEqual(@as(usize, 2), threads.len);
    try testing.expect(std.mem.startsWith(u8, threads[0].expr, "main_thread"));
    try expectIcons(&.{ .thread, .right_arrow }, threads[0].icons);
    try testing.expectEqualStrings("unnamed", threads[1].expr);
    try expectIcons(&.{ .thread, .locked }, threads[1].icons);
    try testing.expect(threads[0].can_expand);
    // the switch of a thread is whether it runs
    try testing.expect((try eval.bundles.valueEvalFromEval(c, try eval.bundles.evalFromString(c, "query:threads[0].active"))).value.int == 1);
    try testing.expect((try eval.bundles.valueEvalFromEval(c, try eval.bundles.evalFromString(c, "query:threads[1].active"))).value.int == 0);
    try testing.expectEqual(@as(u64, 101), (try eval.bundles.valueEvalFromEval(c, try eval.bundles.evalFromString(c, "query:threads[1].id"))).value.int);

    const processes = try watch_rows.of(c, a, &view, &ev.rules, "query:processes");
    try testing.expectEqual(@as(usize, 1), processes.len);
    try testing.expectEqualStrings("main.exe  (PID: 4242)", processes[0].expr);
    try expectIcons(&.{.threads}, processes[0].icons);

    const modules = try watch_rows.of(c, a, &view, &ev.rules, "query:modules");
    try testing.expectEqual(@as(usize, 1), modules.len);
    try testing.expectEqualStrings("main.exe  main.pdb", modules[0].expr);

    // a module's members, expanded: its files as text and its range
    var module_view: eval.viz.View = .init(testing.allocator);
    defer module_view.deinit();
    _ = try watch_rows.of(c, a, &module_view, &ev.rules, "query:modules");
    try expandRow(c, a, &module_view, &ev, "query:modules", 1);
    const expanded = try watch_rows.of(c, a, &module_view, &ev.rules, "query:modules");
    const dbg = watch_rows.find(expanded, ".dbg") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("C:\\work\\main.pdb", dbg.value);
    try testing.expect(!dbg.can_expand);
    try testing.expect(watch_rows.find(expanded, ".vaddr_range") != null);

    // a process's own threads, by its member
    var process_view: eval.viz.View = .init(testing.allocator);
    defer process_view.deinit();
    try testing.expectEqual(@as(usize, 2), (try watch_rows.of(c, a, &process_view, &ev.rules, "query:processes[0].threads")).len);
}

test "ide debugger lists: a module's title says how its debug info stands" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var m = entities[3];
    m.dbg_state = .loading;
    try testing.expectEqualStrings("main.exe  Loading debug info", try titles.entityPlain(a, null, &m));
    try testing.expectEqual(ui.icons.Kind.circle_filled, (titles.entityAfter(&m) orelse return error.TestUnexpectedResult).kind);
    m.dbg_state = .missing;
    try testing.expectEqualStrings("main.exe  Debug info not found", try titles.entityPlain(a, null, &m));
    try testing.expectEqualStrings("bad_pop", (titles.entityAfter(&m) orelse return error.TestUnexpectedResult).tag);
    // a module whose debug info is in its own file names no other
    m.dbg_state = .loaded;
    m.dbg_path = m.name;
    try testing.expectEqualStrings("main.exe", try titles.entityPlain(a, null, &m));
    try testing.expectEqual(ui.icons.Kind.check, (titles.entityAfter(&m) orelse return error.TestUnexpectedResult).kind);
    // only modules have one
    try testing.expect(titles.entityAfter(&entities[0]) == null);
}

test "ide debugger lists: a thread that is not the selected one has its call stack in its title" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ev: Evaluator = .init(testing.allocator);
    defer ev.deinit();
    var regs = std.mem.zeroes(frames.RegBlock);
    regs.rip = 0x140001000;
    _ = try ev.scope(1, .{ .thread = main_thread, .process = proc, .regs = regs, .entities = &entities });
    // as the engine's unwinding would give it, innermost first
    const stack = [_]Evaluator.Frame{
        .{ .ip = 0x7ff800001000, .inline_depth = 0, .module = "ntdll.dll" },
        .{ .ip = 0x140002000, .inline_depth = 0, .module = "main.exe", .procedure = "work" },
        .{ .ip = 0x140003000, .inline_depth = 0, .module = "main.exe", .procedure = "worker_main" },
    };
    try ev.thread_stacks.append(ev.arena.allocator(), .{ .thread = worker, .frames = &stack });
    try testing.expectEqualStrings("unnamed worker_main > work > ???", try titles.entityPlain(a, &ev, &entities[2]));

    // and as the rows of its member, each named by its thread
    const c = &ev.ctx;
    var view: eval.viz.View = .init(testing.allocator);
    defer view.deinit();
    const own = try watch_rows.of(c, a, &view, &ev.rules, "query:threads[1].call_stack");
    try testing.expectEqual(@as(usize, 3), own.len);
    try testing.expectEqual(@as(?u64, 2), own[2].frame);
    try testing.expect(std.mem.find(u8, own[2].value, "0x140003000") != null);
    try testing.expectEqualStrings("main.exe", own[2].third);
    const t = try table.treeOf(c, a, &view, .{ .query = "query:threads[1].call_stack", .rules = &ev.rules });
    const info = try cells.rowInfo(c, a, &ev.rules, &try eval.viz.rows.rowFromNum(c, a, &view, &t.ranges, 1));
    try testing.expect((info.frame_thread orelse return error.TestUnexpectedResult).eql(worker));
}

/// The kinds of `got`, in order, are `want`.
fn expectIcons(want: []const ui.icons.Kind, got: []const titles.Icon) !void {
    try testing.expectEqual(want.len, got.len);
    for (want, got) |w, g| try testing.expectEqual(w, g.kind);
}

/// Expands row `n` (from 1) of `query`'s table.
fn expandRow(c: *eval.Ctx, a: std.mem.Allocator, view: *eval.viz.View, ev: *Evaluator, query: []const u8, n: u64) !void {
    const t = try table.treeOf(c, a, view, .{ .query = query, .rules = &ev.rules });
    const r = try eval.viz.rows.rowFromNum(c, a, view, &t.ranges, n);
    try view.setExpansion(r.block.key, r.key, true);
}

test "ide debugger lists: breakpoints and targets from the project's settings" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var ev: Evaluator = .init(testing.allocator);
    defer ev.deinit();
    const bps = [_]project.debugging.Breakpoint{
        .{ .file = "src/main.c", .line = 3, .column = 1, .hit_count = 2 },
        .{ .address = "main", .condition = "x > 1", .enabled = false },
    };
    const targets = [_]project.debugging.Target{.{ .label = "tests", .executable = "zig-out/bin/app.exe", .arguments = "--fast", .enabled = true }};
    const c = try ev.scope(1, .{ .entries = .{ .breakpoints = &bps, .targets = &targets }, .stop_breakpoint = 1 });
    var view: eval.viz.View = .init(testing.allocator);
    defer view.deinit();

    // the commands first, whatever the filter keeps
    const all = try watch_rows.of(c, a, &view, &ev.rules, "query:breakpoints");
    try testing.expectEqual(@as(usize, 4), all.len);
    try testing.expectEqualStrings("Add Breakpoint", all[0].expr);
    try testing.expectEqualStrings("Clear Breakpoints", all[1].expr);
    try testing.expect(!all[0].can_expand);
    try testing.expectEqual(@as(usize, 2), (try watch_rows.filtered(c, a, &view, &ev.rules, "query:breakpoints", "zzz")).len);
    const rows = all[2..];
    // the one the last stop was at marked, with its hits
    try testing.expectEqualStrings("main.c:3:1  (2 hits)", rows[0].expr);
    try expectIcons(&.{ .right_arrow, .circle_filled }, rows[0].icons);
    try expectIcons(&.{.circle_filled}, rows[1].icons);
    try testing.expectEqualStrings("main  if x > 1  (Disabled)", rows[1].expr);
    try testing.expect((try eval.bundles.valueEvalFromEval(c, try eval.bundles.evalFromString(c, "query:breakpoints[1].enabled"))).value.int == 0);
    try testing.expectEqual(@as(u64, 2), (try eval.bundles.valueEvalFromEval(c, try eval.bundles.evalFromString(c, "query:breakpoints[0].hit_count"))).value.int);

    const with_commands = try watch_rows.of(c, a, &view, &ev.rules, "query:targets");
    try testing.expectEqual(@as(usize, 2), with_commands.len);
    try testing.expectEqualStrings("Add Target", with_commands[0].expr);
    const ts = with_commands[1..];
    try testing.expectEqualStrings("tests  app.exe  --fast", ts[0].expr);
    var target_view: eval.viz.View = .init(testing.allocator);
    defer target_view.deinit();
    try expandRow(c, a, &target_view, &ev, "query:targets", 2);
    const members = try watch_rows.of(c, a, &target_view, &ev.rules, "query:targets");
    const args = watch_rows.find(members, ".arguments") orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("--fast", args.value);
    // `enabled` is the row's switch, not a member row
    try testing.expect(watch_rows.find(members, ".enabled") == null);
}

fn has(f: *Fixture, string: []const u8) bool {
    const root = f.h.state.rootBox() orelse return false;
    return harness.findString(root, string) != null;
}

/// Clicks the window's last box keyed by `string`.
fn clickLast(f: *Fixture, string: []const u8) !void {
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    var last: ?*ui.core.Box = null;
    var it: ?*ui.core.Box = root;
    while (it) |b| : (it = b.recDfPre(root).next) {
        if (harness.findKey(b, string) == b) last = b;
    }
    const at = (last orelse return error.TestUnexpectedResult).rect.center();
    try f.h.moveMouse(at.x, at.y);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.release(.left);
    try f.step();
    try f.step();
}

test "ide debugger lists: a target's switch among its rows, kept in the project" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = project.Settings.file_name, .data = "target: { executable: \"a.exe\", enabled: 1 }\n" });
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    const p = try f.frame.projects.get(io);
    try f.frame.queue.push(views.targets_name, .{ .panel = f.frame.tree.focused.id });
    for (0..2) |_| try f.step();
    try f.click(.left, "###expander");
    // down to the last row, which is out of sight
    for (0..12) |_| try f.key(.down, 0);
    const t = p.settings.debugging.targets.items;
    for ([_]bool{ true, false }) |on| {
        try clickLast(&f, "###toggle");
        try testing.expectEqual(on, t[0].debug_subprocesses);
        try testing.expect(t[0].enabled);
        const text = try tmp.dir.readFileAlloc(io, project.Settings.file_name, a, .limited(1 << 16));
        try testing.expectEqual(on, std.mem.find(u8, text, "debug_subprocesses") != null);
    }
}

test "ide debugger lists: a breakpoint disabled from its row in the Breakpoints view, kept in the project" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = "main.c", .data = "int main(void) {\n  return 0;\n}\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    const p = try f.frame.projects.get(io);
    _ = try p.toggleBreakpoint(io, try p.pathOf(a, "main.c"), 2, 1);
    try f.frame.queue.push(views.breakpoints_name, .{ .panel = f.frame.tree.focused.id });
    try f.step();
    try f.step();
    try testing.expect(has(&f, "main.c:2:1"));

    try f.click(.left, "###toggle");
    try testing.expect(!p.settings.debugging.breakpoints.items[0].enabled);
    try testing.expect(has(&f, "main.c:2:1  (Disabled)"));
    const text = try tmp.dir.readFileAlloc(io, project.Settings.file_name, a, .limited(1 << 16));
    try testing.expect(std.mem.find(u8, text, "enabled") != null);

    // Delete takes it out, below the two commands
    for (0..3) |_| try f.key(.down, 0);
    try f.key(.delete, 0);
    try testing.expectEqual(@as(usize, 0), p.settings.debugging.breakpoints.items.len);

    // Add Breakpoint: a function by its name, once, and a line; Clear Breakpoints
    const bps = &p.settings.debugging.breakpoints;
    for (0..2) |_| {
        try f.frame.queue.push("add_breakpoint", .{ .string = "main" });
        try f.step();
    }
    try testing.expectEqual(@as(usize, 1), bps.items.len);
    try testing.expectEqualStrings("main", bps.items[0].address);
    try f.frame.queue.push("add_breakpoint", .{ .string = try a.print("{s}:3", .{try p.pathOf(a, "main.c")}) });
    try f.step();
    try testing.expectEqualStrings("main.c", bps.items[1].file);
    try testing.expectEqual(@as(u32, 3), bps.items[1].line);
    // its button, after the title and the switch, takes the last one out: the
    // cursor is on the first, whose key is that of the one deleted
    try f.key(.down, 0);
    for (0..2) |_| try f.key(.right, 0);
    try f.key(.@"return", 0);
    try testing.expectEqual(@as(usize, 1), bps.items.len);
    try testing.expectEqualStrings("main", bps.items[0].address);
    try f.frame.queue.push("clear_breakpoints", .{});
    try f.step();
    try testing.expectEqual(@as(usize, 0), bps.items.len);

    // its row asks in the view's own query row, which filters nothing then
    try f.key(.down, 0);
    try f.key(.@"return", 0);
    try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(views.breakpoints_name, tab.view);
    try testing.expect(has(&f, "Clear Breakpoints"));
    try f.typeText("helper");
    try f.key(.@"return", 0);
    try f.step();
    try testing.expectEqual(@as(usize, 1), bps.items.len);
    try testing.expectEqualStrings("helper", bps.items[0].address);
    try testing.expect(has(&f, "helper"));
}
