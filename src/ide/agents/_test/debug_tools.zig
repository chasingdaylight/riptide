//! Tests: the debugger's tools on RIPTIDE's MCP server, answered from a
//! made-up stop with no engine and no debuggee: the status, the threads,
//! modules and breakpoints, what the debuggees wrote, the call stack, a
//! frame's registers, an expression with its members, and memory and code
//! as the tools write them.
const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const debug = @import("../../../debug/__root__.zig");
const frames = @import("../../debugger/frames.zig");
const snapshot = @import("../../debugger/snapshot.zig");
const project = @import("../../../project/__root__.zig");
const Debugger = @import("../../debugger/Debugger.zig");
const calls = @import("call.zig");
const debug_memory = @import("../debug_memory.zig");
const tools = @import("../tools.zig");
const control_tools = @import("../control_tools.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const Handle = debug.engine.Handle;
const Value = std.json.Value;
const call = calls.call;
const get = calls.get;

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

/// A stop of the main thread in `f`, inlined into `main`, called from a
/// module with no debug info.
const Stop = struct {
    regs: [3]frames.RegBlock,
    rows: [3]frames.Row,

    fn init(self: *Stop) void {
        self.regs = @splat(std.mem.zeroes(frames.RegBlock));
        self.regs[0].rip = 0x1010;
        self.regs[1].rip = 0x1010;
        self.regs[2].rip = 0x2020;
        self.regs[2].rsp = 0xabc0;
        self.rows = .{
            .{ .place = .{ .file = "main.c", .line = 2, .procedure = "f", .module = "main.exe" }, .vaddr = 0x1010, .regs = self.regs[0], .inline_depth = 1 },
            .{ .place = .{ .file = "main.c", .line = 5, .procedure = "main", .module = "main.exe" }, .vaddr = 0x1010, .regs = self.regs[1] },
            .{ .place = .{ .module = "kernel32.dll" }, .vaddr = 0x2020, .regs = self.regs[2] },
        };
    }

    /// Made `f`'s debugger's stop, at a breakpoint.
    fn apply(self: *Stop, d: *Debugger) void {
        d.processes = 1;
        d.entities = &entities;
        d.last_stop = .{ .kind = .stopped, .cause = .user_breakpoint, .u64_code = 1 };
        d.stopped = .{ .thread = main_thread, .process = proc, .vaddr = 0x1010, .place = self.rows[0].place };
        d.stack.rows = &self.rows;
    }
};

fn forget(d: *Debugger) void {
    d.stack.rows = &.{};
    d.stopped = null;
    d.last_stop = null;
    d.processes = 0;
    d.entities = &.{};
}

fn str(v: Value, name: []const u8) ![]const u8 {
    const got = try get(v, name);
    return if (got == .string) got.string else error.NotAString;
}

fn int(v: Value, name: []const u8) !i64 {
    const got = try get(v, name);
    return if (got == .integer) got.integer else error.NotAnInteger;
}

fn items(v: Value, name: []const u8) ![]const Value {
    const got = try get(v, name);
    return if (got == .array) got.array.items else error.NotAnArray;
}

/// The error the tool `name` answers with.
fn failure(f: *Fixture, a: std.mem.Allocator, name: []const u8, args: ?[]const u8) ![]const u8 {
    const ans = try calls.ask(f, a, name, args, true) orelse return error.Waits;
    if (!ans.is_error) return error.NoError;
    return ans.text;
}

test "ide agent debug tools: listed after the editor's, read-only but those that control the debugger" {
    var names: std.ArrayList([]const u8) = .empty;
    defer names.deinit(testing.allocator);
    for (tools.list, 0..) |t, i| {
        try testing.expectEqual(i < tools.list.len - control_tools.list.len, t.read_only);
        try names.append(testing.allocator, t.name);
    }
    for ([_][]const u8{ "debug_status", "threads", "call_stack", "locals", "evaluate", "watches", "registers", "read_memory", "disassemble", "modules", "breakpoints", "debug_output" }) |want| {
        for (names.items) |n| {
            if (std.mem.eql(u8, n, want)) break;
        } else return error.TestUnexpectedResult;
    }
    try testing.expectEqualStrings("get_open_files", names.items[0]);
}

test "ide agent debug tools: the status with nothing, running, and stopped at a breakpoint" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const d = &f.frame.debugger;

    try testing.expectEqualStrings("none", try str(try call(&f, a, "debug_status", null), "state"));
    d.running = true;
    try testing.expectEqualStrings("running", try str(try call(&f, a, "debug_status", null), "state"));
    d.running = false;

    var stop: Stop = undefined;
    stop.init();
    stop.apply(d);
    defer forget(d);
    const st = try call(&f, a, "debug_status", null);
    try testing.expectEqualStrings("stopped", try str(st, "state"));
    const why = try get(st, "stop");
    try testing.expectEqualStrings("breakpoint", try str(why, "reason"));
    try testing.expectEqualStrings("Stopped at a breakpoint", try str(why, "explanation"));
    try testing.expectEqual(@as(i64, 100), try int(why, "thread"));
    try testing.expectEqual(@as(i64, 1), try int(why, "breakpoint"));
    try testing.expectEqualStrings("0x1010", try str(why, "address"));
    try testing.expectEqualStrings("f", try str(why, "function"));
    try testing.expectEqual(@as(i64, 2), try int(why, "line"));
    try testing.expectEqual(@as(i64, 0), try int(st, "selected_frame"));

    // an exception says its code
    d.last_stop = .{ .kind = .stopped, .cause = .interrupted_by_exception, .exception_kind = .memory_read, .exception_code = 0xc0000005, .vaddr_rng = .{ .min = 0x10, .max = 0x18 } };
    const ex = try get(try call(&f, a, "debug_status", null), "stop");
    try testing.expectEqualStrings("exception", try str(ex, "reason"));
    try testing.expectEqualStrings("0xc0000005", try str(ex, "exception_code"));
    try testing.expect(std.mem.find(u8, try str(ex, "explanation"), "reading from address 0x10") != null);

    // a kernel dump says its bug check
    d.last_stop = .{ .kind = .stopped, .cause = .interrupted_by_bug_check, .exception_code = 0xd1, .string = "Stopped by bug check 0xd1" };
    const check = try get(try call(&f, a, "debug_status", null), "stop");
    try testing.expectEqualStrings("bug_check", try str(check, "reason"));
    try testing.expectEqualStrings("0xd1", try str(check, "bug_check"));
    try testing.expectEqualStrings("Stopped by bug check 0xd1", try str(check, "explanation"));

    // and a C++ one what it threw, its text on the explanation's one line
    d.last_stop = .{ .kind = .stopped, .cause = .interrupted_by_exception, .exception_kind = .cpp_throw, .exception_code = 0xe06d7363, .thrown = .{ .object = 0x10, .type_name = "std::runtime_error", .message = "no such\nfile" } };
    const thrown = try get(try call(&f, a, "debug_status", null), "stop");
    try testing.expectEqualStrings("std::runtime_error", try str(thrown, "exception_type"));
    try testing.expectEqualStrings("no such\nfile", try str(thrown, "exception_message"));
    try testing.expectEqualStrings("Stopped by a C++ exception: std::runtime_error (\"no such file\")", try str(thrown, "explanation"));
}

test "ide agent debug tools: threads and modules from the engine's entities" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    var stop: Stop = undefined;
    stop.init();
    stop.apply(&f.frame.debugger);
    defer forget(&f.frame.debugger);

    const ts = try items(try call(&f, a, "threads", null), "threads");
    try testing.expectEqual(@as(usize, 2), ts.len);
    try testing.expectEqual(@as(i64, 100), try int(ts[0], "id"));
    try testing.expectEqualStrings("main_thread", try str(ts[0], "name"));
    try testing.expectEqual(@as(i64, 4242), try int(ts[0], "process"));
    try testing.expect((try get(ts[0], "selected")).bool);
    try testing.expect((try get(ts[1], "frozen")).bool and !(try get(ts[1], "selected")).bool);

    const ms = try items(try call(&f, a, "modules", null), "modules");
    try testing.expectEqual(@as(usize, 1), ms.len);
    try testing.expectEqualStrings("C:\\work\\main.exe", try str(ms[0], "path"));
    try testing.expectEqualStrings("0x140000000", try str(ms[0], "base"));
    try testing.expectEqualStrings("C:\\work\\main.pdb", try str(ms[0], "debug_info"));
    try testing.expectEqualStrings("loaded", try str(ms[0], "debug_info_state"));
}

test "ide agent debug tools: the project's breakpoints with their hits" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try tmp.dir.writeFile(io, .{ .sub_path = project.Settings.file_name, .data = "breakpoint: { source_location: \"main.c:3\", condition: \"x > 1\" }\nbreakpoint: { address_location: \"0x1010\", enabled: 0 }\n" });
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    p.settings.debugging.breakpoints.items[0].hit_count = 2;

    const bs = try items(try call(&f, a, "breakpoints", null), "breakpoints");
    try testing.expectEqual(@as(usize, 2), bs.len);
    try testing.expectEqual(@as(i64, 1), try int(bs[0], "number"));
    try testing.expectEqual(@as(i64, 3), try int(bs[0], "line"));
    try testing.expectEqualStrings("x > 1", try str(bs[0], "condition"));
    try testing.expectEqual(@as(i64, 2), try int(bs[0], "hit_count"));
    try testing.expect((try get(bs[0], "enabled")).bool);
    try testing.expectEqualStrings("0x1010", try str(bs[1], "address"));
    try testing.expect(!(try get(bs[1], "enabled")).bool);
    try testing.expectError(error.Missing, calls.get(bs[1], "line"));
}

test "ide agent debug tools: what the debuggees wrote, its end kept, made empty at a new start" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const d = &f.frame.debugger;

    try d.wrote("hello\n");
    try d.wrote("bad \xff byte\n");
    const out = try call(&f, a, "debug_output", null);
    try testing.expectEqualStrings("hello\nbad \u{fffd} byte\n", try str(out, "text"));
    try testing.expect(!(try get(out, "truncated")).bool);
    const end = try call(&f, a, "debug_output", "{\"max_bytes\":5}");
    try testing.expectEqualStrings("byte\n", try str(end, "text"));
    try testing.expect((try get(end, "truncated")).bool);

    // the last `max_output` bytes are kept
    const big = try a.alloc(u8, Debugger.max_output - 3);
    @memset(big, 'x');
    try d.wrote(big);
    try testing.expectEqual(Debugger.max_output, d.output.items.len);
    try testing.expectEqualStrings("te\nx", d.output.items[0..4]);

    // the first process of a new run starts it again
    try d.apply(&.{.{ .kind = .new_proc }});
    try testing.expectEqual(@as(usize, 0), d.output.items.len);
    try testing.expect(std.mem.find(u8, try failure(&f, a, "debug_output", "{\"max_bytes\":\"x\"}"), "max_bytes is") != null);
}

test "ide agent debug tools: a call stack, a frame's registers, an expression and its members" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const d = &f.frame.debugger;
    try testing.expectEqualStrings("Nothing is stopped.", try failure(&f, a, "call_stack", null));
    try testing.expectEqualStrings("Nothing is stopped.", try failure(&f, a, "locals", null));
    // an expression needs no stop
    const sum = try get(try call(&f, a, "evaluate", "{\"expression\":\"1 + 2\"}"), "value");
    try testing.expectEqualStrings("3", try str(sum, "value"));
    // with no project, no watches, the row that adds one left out
    try testing.expectEqual(@as(usize, 0), (try items(try call(&f, a, "watches", null), "values")).len);

    var stop: Stop = undefined;
    stop.init();
    stop.apply(d);
    defer forget(d);

    const cs = try call(&f, a, "call_stack", null);
    try testing.expectEqual(@as(i64, 100), try int(cs, "thread"));
    const fs = try items(cs, "frames");
    try testing.expectEqual(@as(usize, 3), fs.len);
    try testing.expectEqualStrings("f", try str(fs[0], "function"));
    try testing.expectEqual(@as(i64, 1), try int(fs[0], "inline_depth"));
    try testing.expectEqualStrings("main.c", try str(fs[1], "file"));
    try testing.expectEqual(@as(i64, 5), try int(fs[1], "line"));
    try testing.expectEqualStrings("kernel32.dll", try str(fs[2], "module"));
    try testing.expectEqualStrings("0x2020", try str(fs[2], "address"));
    try testing.expectError(error.Missing, calls.get(fs[2], "line"));
    try testing.expectEqualStrings("No thread 7.", try failure(&f, a, "call_stack", "{\"thread\":7}"));

    // the third frame's registers, not the selected one's
    const regs = try items(try call(&f, a, "registers", "{\"frame\":2}"), "values");
    const rsp = for (regs) |r| {
        if (std.mem.eql(u8, try str(r, "name"), "reg:rsp")) break r;
    } else return error.TestUnexpectedResult;
    try testing.expectEqualStrings("0xabc0", try str(rsp, "value"));
    try testing.expect(std.mem.find(u8, try failure(&f, a, "registers", "{\"frame\":3}"), "No frame 3") != null);

    // a set's members to the depth asked for
    const shallow = try get(try call(&f, a, "evaluate", "{\"expression\":\"query:registers\",\"depth\":0}"), "value");
    try testing.expect((try get(shallow, "more")).bool);
    try testing.expectError(error.Missing, calls.get(shallow, "members"));
    const deep = try get(try call(&f, a, "evaluate", "{\"expression\":\"query:registers\",\"frame\":2}"), "value");
    const members = try items(deep, "members");
    try testing.expect(members.len > 16);
    const bad = try get(try call(&f, a, "evaluate", "{\"expression\":\"nothing_here\"}"), "value");
    try testing.expect((try get(bad, "error")).bool);
}

test "ide agent debug tools: memory and code need the engine, and are written as lines" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    var stop: Stop = undefined;
    stop.init();
    stop.apply(&f.frame.debugger);
    defer forget(&f.frame.debugger);
    try testing.expectEqualStrings("Nothing is stopped.", try failure(&f, a, "read_memory", "{\"address\":\"rsp\"}"));
    try testing.expectEqualStrings("size is from 1 to 4096", try failure(&f, a, "read_memory", "{\"address\":\"rsp\",\"size\":5000}"));
    try testing.expectEqualStrings("Nothing is stopped.", try failure(&f, a, "disassemble", null));

    // bytes, one that cannot be read, and their text
    const data = "Hi\x00\x01" ++ "0123456789abcdefXY";
    const bad = [_]u64{1 << 3};
    const lines = try debug_memory.hexLines(a, 0x1000, data.len, data, &bad);
    try testing.expectEqual(@as(usize, 2), lines.len);
    try testing.expectEqualStrings("0x0000000000001000  48 69 00 ?? 30 31 32 33 34 35 36 37 38 39 61 62  Hi.?0123456789ab", lines[0]);
    try testing.expect(std.mem.startsWith(u8, lines[1], "0x0000000000001010  63 64 65 66 58 59   "));
    try testing.expect(std.mem.endsWith(u8, lines[1], "  cdefXY"));

    // a few instructions before the address, and as many as asked from it
    const code = [_]u8{ 0x90, 0x90, 0x90, 0x48, 0x89, 0xe5, 0xc3, 0xcc };
    const info = try debug.disasm.text.fromCode(a, .{ .vaddr = 0x2000 }, &code, .{});
    const got = try debug_memory.instructions(a, info, 0x2000, 0x2003, 2);
    try testing.expectEqual(@as(usize, 5), got.len);
    try testing.expectEqualStrings("0x2000", got[0].address orelse return error.TestUnexpectedResult);
    try testing.expect(got[3].here orelse false);
    try testing.expect(std.mem.find(u8, got[3].instruction orelse "", "mov") != null);
    try testing.expect(std.mem.find(u8, got[4].instruction orelse "", "ret") != null);
    // inside an instruction: none
    try testing.expectEqual(@as(usize, 0), (try debug_memory.instructions(a, info, 0x2000, 0x2004, 2)).len);
}
