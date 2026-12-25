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
const attach_commands = @import("../attach.zig");
const agent_call = @import("../../agents/_test/call.zig");
const agent_tools = @import("../../agents/tools.zig");
const disasm_view = @import("../disasm/view.zig");
const follow = @import("../hover/follow.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const memory_settings = @import("../memory/settings.zig");
const memory_view = @import("../memory/view.zig");
const output_view = @import("../../output_view.zig");
const problems_view = @import("../../problems_view.zig");
const watch_views = @import("../watch/views.zig");
const watch_rows = @import("../watch/text_rows.zig");
const Settings = @import("../../../project/Settings.zig");
const Tab = @import("../../../ui/__root__.zig").panels.Tab;

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;

/// Steps until `cond` holds, for ten seconds at most.
pub fn stepUntil(f: *Fixture, comptime cond: fn (*Fixture) bool) !void {
    for (0..1000) |_| {
        try f.step();
        if (cond(f)) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

pub fn stopped(f: *Fixture) bool {
    const d = &f.frame.debugger;
    const s = d.stopped orelse return false;
    return s.place != null and !d.place_new and d.stack.done;
}

fn begun(f: *Fixture) bool {
    return f.frame.debugger.dap.session != null;
}

pub fn ended(f: *Fixture) bool {
    return !f.frame.debugger.active() and f.frame.debugger.dap.session == null;
}

/// The rows of `query`, opened two levels deep, once the row of `name`
/// says `want`.
pub fn rowsWhen(f: *Fixture, a: std.mem.Allocator, view: *eval.viz.View, query: []const u8, name: []const u8, want: []const u8) ![]watch_rows.Row {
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

/// `projectOf` with one target.
fn project(f: *Fixture, tmp: *testing.TmpDir, a: std.mem.Allocator, arguments: []const u8) ![]const u8 {
    return projectOf(f, tmp, a, &.{arguments});
}

/// A project in `tmp` whose adapter is the fake one, a target for each of
/// `arguments` given it (`prog1.exe`, `prog2.exe`), with a breakpoint at
/// line 12 of their `main.c`; its folder.
pub fn projectOf(f: *Fixture, tmp: *testing.TmpDir, a: std.mem.Allocator, arguments: []const []const u8) ![]const u8 {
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
    var targets: std.ArrayList(u8) = .empty;
    for (arguments, 1..) |x, i| try targets.appendSlice(a, try a.print("target: {{ executable: \"prog{d}.exe\", arguments: \"{s}\", enabled: 1 }}\n", .{ i, x }));
    const settings = try a.print("debug_adapter: \"{s}\"\n{s}breakpoint: {{ source_location: \"{s}/main.c:12\" }}\n", .{ adapter, targets.items, abs });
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

    try f.select(problems_view.name);
    try testing.expectEqualStrings(problems_view.name, f.shownBeside(output_view.name) orelse "");
    try f.frame.queue.push("run", .{});
    try stepUntil(&f, stopped);
    const d = &f.frame.debugger;
    try testing.expectEqualStrings("Stopped at a breakpoint at main.c:12", f.frame.status);
    // the view the program's output goes to is shown
    try testing.expectEqualStrings(output_view.name, f.shownBeside(output_view.name) orelse "");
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
pub fn atLine(f: *Fixture, line: u32) !void {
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

/// Steps until `string` is drawn.
fn shows(f: *Fixture, string: []const u8) !void {
    for (0..1000) |_| {
        try f.step();
        if (has(f, string)) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

/// Steps until the cursor of Memory tab `tab` is at `vaddr`.
fn cursorAt(f: *Fixture, tab: *const Tab, vaddr: u64) !void {
    for (0..1000) |_| {
        try f.step();
        if (memory_settings.of(tab).cursor == vaddr) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

test "ide debugger: through a debug adapter, Memory and Disassembly read the memory it reads" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    _ = try project(&f, &tmp, a, "");
    try f.frame.queue.push("run", .{});
    try atLine(&f, 12);
    const panel = f.frame.tree.focused.id;

    // the code at the frame's address
    try f.frame.queue.push(disasm_view.name, .{ .panel = panel });
    try shows(&f, "(read only)");
    const store = &f.frame.debugger.disasm;
    for (0..1000) |_| {
        try f.step();
        if (store.tabs.count() != 0) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    var it = store.tabs.valueIterator();
    const code = try (it.next() orelse return error.TestUnexpectedResult).buf.slice(a, .{ .min = 0, .max = 4000 });
    try testing.expect(std.mem.find(u8, code, "push rbp") != null and std.mem.find(u8, code, "mov rbp, rsp") != null);

    // its bytes, and one typed over
    try f.frame.queue.push(memory_view.name, .{ .panel = panel });
    try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try memory_view.gotoAddress(&f.frame, tab.id, "0x140001010");
    try shows(&f, "e5");
    try f.typeText("9");
    try f.typeText("0");
    try shows(&f, "90");
    const s = f.frame.debugger.dap.session orelse return error.TestUnexpectedResult;
    var byte: [1]u8 = undefined;
    _ = try s.memory.read(0x140001010, &byte, null, null);
    try testing.expectEqual(0x90, byte[0]);

    // the values of the bytes at the cursor, an address the program's own
    // evaluator knows
    try memory_view.gotoAddress(&f.frame, tab.id, "0x140001000 + 0x10");
    try shows(&f, "0x4890");
    // one only the adapter knows, and what it says of one it does not
    try memory_view.gotoAddress(&f.frame, tab.id, "&p");
    try cursorAt(&f, tab, 0x140001020);
    try memory_view.gotoAddress(&f.frame, tab.id, "nothing");
    const refused = "The address could not be evaluated: Cannot evaluate this.";
    for (0..1000) |_| {
        try f.step();
        if (std.mem.eql(u8, f.frame.status, refused)) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    try cursorAt(&f, tab, 0x140001020);
    // Go To Memory: a variable's bytes
    try memory_view.gotoAddress(&f.frame, tab.id, "0x140001010");
    try cursorAt(&f, tab, 0x140001010);
    try f.frame.queue.push("go_to_memory", .{ .string = "p" });
    try cursorAt(&f, tab, 0x140001020);
    // of one whose value says no address, its address is asked for: by name,
    // and as the Locals view names it
    try f.frame.queue.push("go_to_memory", .{ .string = "x" });
    try cursorAt(&f, tab, 0x140001018);
    try f.frame.queue.push("go_to_memory", .{ .string = "p" });
    try cursorAt(&f, tab, 0x140001020);
    const x = for (s.values.locals orelse return error.TestUnexpectedResult) |id| {
        if (std.mem.eql(u8, (s.values.get(id) orelse continue).name, "x")) break id;
    } else return error.TestUnexpectedResult;
    try f.frame.queue.push("go_to_memory", .{ .string = try a.print("dap[{d}]", .{x}) });
    try cursorAt(&f, tab, 0x140001018);

    // the byte under the mouse is one for the other views to light
    const over = try f.center("###row_container");
    try f.h.moveMouse(over.x, over.y);
    try f.step();
    const span = f.frame.debugger.rich_hover.now orelse return error.TestUnexpectedResult;
    try testing.expectEqual(tab.id, span.tab);
    try testing.expectEqual(@as(u64, 1), span.range.len());
    try f.h.moveMouse(1, 1);
    try f.step();
    try testing.expect(f.frame.debugger.rich_hover.now == null);
}

/// Tool `name`'s answer once it need not wait.
fn tool(f: *Fixture, a: std.mem.Allocator, answer: agent_tools.AnswerFn, name: []const u8, args: ?[]const u8) !agent_tools.Answer {
    for (0..1000) |_| {
        if (try agent_call.askOn(f, a, answer, name, args, false, 0)) |ans| return ans;
        try f.step();
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

test "ide debugger: through a debug adapter, the agents' tools read and write what it has" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    _ = try project(&f, &tmp, a, "");
    try f.frame.queue.push("run", .{});
    try atLine(&f, 12);
    const read = agent_tools.answer;

    const status = try tool(&f, a, read, "debug_status", null);
    try testing.expect(std.mem.find(u8, status.text, "\"breakpoint\"") != null);
    const threads = try tool(&f, a, read, "threads", null);
    try testing.expect(std.mem.find(u8, threads.text, "worker") != null);
    const locals = try tool(&f, a, read, "locals", "{\"depth\":1}");
    // a struct's members with it
    try testing.expect(std.mem.find(u8, locals.text, "\"y\"") != null);
    const value = try tool(&f, a, read, "evaluate", "{\"expression\":\"x + 1\"}");
    try testing.expect(std.mem.find(u8, value.text, "\"4\"") != null);
    const other = try tool(&f, a, read, "locals", "{\"frame\":1}");
    try testing.expect(other.is_error);
    const bytes = try tool(&f, a, read, "read_memory", "{\"address\":\"0x140001010\",\"size\":16}");
    try testing.expect(std.mem.find(u8, bytes.text, "55 48 89 e5") != null);
    const code = try tool(&f, a, read, "disassemble", "{\"count\":2}");
    try testing.expect(std.mem.find(u8, code.text, "push rbp") != null);

    // written, as agents may in a trusted project with the setting on
    try f.frame.trust.add(try (if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult).settingsPath(a), .{ .control = true });
    const set = try tool(&f, a, read, "write_value", "{\"expression\":\"x\",\"value\":\"9\"}");
    try testing.expect(!set.is_error);
    var view: eval.viz.View = .init(testing.allocator);
    defer view.deinit();
    _ = try rowsWhen(&f, a, &view, "query:locals", "x", "9");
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
    try testing.expectEqualStrings("The debug adapter exited with code 0 before the program ended: It went wrong.", f.frame.status);
    try testing.expect(f.frame.debugger.stopped == null);
}

test "ide debugger: a crash dump is opened through the project's debug adapter, where it opens them" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const root = try project(&f, &tmp, a, "");
    const fr = &f.frame;
    const path = try a.print("{s}/a.dmp", .{root});
    // asked for in Locals, which has no table yet
    try fr.queue.push(watch_views.locals_name, .{ .panel = fr.tree.focused.id });
    try f.step();
    try fr.queue.push("open_crash_dump", .{});
    try f.step();
    try f.step();
    try f.typeText("a.dmp");
    try f.key(.@"return", 0);
    try atLine(&f, 10);
    try testing.expectEqualStrings("a.dmp", fr.debugger.entities[0].name);
    try testing.expectEqualStrings("main", fr.debugger.stack.rows[0].place.procedure);
    try fr.queue.push("kill_all", .{});
    try stepUntil(&f, ended);

    const p = if (fr.projects.current) |*p| p else return error.TestUnexpectedResult;
    p.settings.gpa.free(p.settings.debug_adapter);
    p.settings.debug_adapter = "";
    p.settings.debug_adapter = try p.settings.gpa.dupe(u8, "gdb");
    try fr.queue.push("open_crash_dump", .{ .string = path });
    try f.step();
    try testing.expectEqualStrings("The project's debug adapter opens no crash dumps: Open Crash Dump with RIPTIDE's Engine does", fr.status);
    try testing.expect(ended(&f));
}

fn running(f: *Fixture) bool {
    return f.frame.debugger.running and f.frame.debugger.processes != 0;
}

test "ide debugger: Attach lists the processes that run and attaches the debug adapter to one, Detach lets it go" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    _ = try project(&f, &tmp, a, "");
    const fr = &f.frame;

    // this test's own process is among them
    try testing.expect(attach_commands.status(fr, .attach).enabled and !attach_commands.status(fr, .detach).enabled);
    try fr.queue.push("attach", .{});
    try f.step();
    try testing.expectEqualStrings(attach_commands.processes_tag, fr.lister.filter_tag);
    const own = try a.print("{d}", .{std.os.windows.GetCurrentProcessId()});
    const row = for (try attach_commands.items(fr, a)) |x| {
        if (std.mem.eql(u8, x.string, own)) break x;
    } else return error.TestUnexpectedResult;
    try testing.expectEqualStrings("attach", row.command);
    fr.lister.open = false;

    // the fake adapter touches no process
    try fr.queue.push("attach", .{ .string = own });
    try stepUntil(&f, running);
    try testing.expect(attach_commands.status(fr, .attach).enabled and attach_commands.status(fr, .detach).enabled);
    try testing.expectEqualStrings(row.name, fr.debugger.entities[0].name);
    try fr.queue.push("detach", .{});
    try stepUntil(&f, ended);
    try testing.expectEqualStrings("Detached", fr.status);
}

test "ide debugger: through a debug adapter, Disassembly decodes a 32-bit program's code as such" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    _ = try project(&f, &tmp, a, "--x86");
    try f.frame.queue.push("run", .{});
    try atLine(&f, 12);
    try f.frame.queue.push(disasm_view.name, .{ .panel = f.frame.tree.focused.id });
    try shows(&f, "(read only)");
    const store = &f.frame.debugger.disasm;
    for (0..1000) |_| {
        try f.step();
        if (store.tabs.count() != 0) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    var it = store.tabs.valueIterator();
    const code = try (it.next() orelse return error.TestUnexpectedResult).buf.slice(a, .{ .min = 0, .max = 4000 });
    try testing.expect(std.mem.find(u8, code, "push ebp") != null and std.mem.find(u8, code, "mov ebp, esp") != null);
    try testing.expect(std.mem.find(u8, code, "rbp") == null);
}
