//! The debugger's tools that change the debuggee or the project (#463):
//! breakpoints set and removed, watches added and removed, run, step, halt
//! and kill, and a value or memory written. Each asks the user in
//! RIPTIDE's popup first (emanspeaks, 2026-12-23; #455), unless the
//! user turned that off in the trusted project (`trust.zig`, #588), and
//! each goes through what the window does: the Debug menu's commands,
//! queued as a key would queue them, the project's breakpoints and
//! watches, and the value written as a watch row's cell writes it.

const std = @import("std");
const rstd = @import("rstd");
const eval = @import("../../debug/eval/__root__.zig");
const Session = @import("../../debug/dap/Session.zig");
const commit_value = @import("../debugger/commit_value.zig");
const Evaluator = @import("../debugger/Evaluator.zig");
const debug_memory = @import("debug_memory.zig");
const debug_tools = @import("debug_tools.zig");
const Frame = @import("../Frame.zig");
const project = @import("../../project/__root__.zig");
const tools = @import("tools.zig");
const trust = @import("../trust.zig");

const Allocator = std.mem.Allocator;
const Server = rstd.mcp.Server;
const Tool = Server.Tool;
const Reply = tools.Reply;
const Request = tools.Request;
const fail = tools.fail;

const not_stopped = "Nothing is stopped.";
const only_dump = "The thread is of a crash dump, which neither runs nor changes.";

pub const list = [_]Tool{
    .{
        .name = "set_breakpoint",
        .description = "Puts a breakpoint in RIPTIDE's project: at a file's line, or at an address or a function's name, with a condition if one is given. The user is asked first unless they allowed agents to control the debugger.",
        .input_schema =
        \\{"type":"object","properties":{"file":{"type":"string","description":"A source file's path, absolute or from the project's folder."},"line":{"type":"integer","minimum":1},"address":{"type":"string","description":"An address or a function's name, in place of file and line."},"condition":{"type":"string","description":"An expression; the breakpoint stops only where it is not zero."}},"additionalProperties":false}
        ,
        .read_only = false,
    },
    .{
        .name = "remove_breakpoint",
        .description = "Takes a breakpoint out of RIPTIDE's project, by its number as breakpoints gives it. The user is asked first unless they allowed agents to control the debugger.",
        .input_schema =
        \\{"type":"object","properties":{"number":{"type":"integer","minimum":1}},"required":["number"],"additionalProperties":false}
        ,
        .read_only = false,
    },
    .{
        .name = "add_watch",
        .description = "Adds an expression to the project's watches, after the others. The user is asked first unless they allowed agents to control the debugger.",
        .input_schema =
        \\{"type":"object","properties":{"expression":{"type":"string"}},"required":["expression"],"additionalProperties":false}
        ,
        .read_only = false,
    },
    .{
        .name = "remove_watch",
        .description = "Takes a watch expression out of the project, by its number from 1 in the order watches gives them. The user is asked first unless they allowed agents to control the debugger.",
        .input_schema =
        \\{"type":"object","properties":{"number":{"type":"integer","minimum":1}},"required":["number"],"additionalProperties":false}
        ,
        .read_only = false,
    },
    .{
        .name = "run",
        .description = "Runs the debugged programs on, or with none, launches the project's enabled targets (or the target numbered, made the one enabled) and runs them to a breakpoint, an exception or their end; debug_status says where they stopped. The user is asked first unless they allowed agents to control the debugger.",
        .input_schema =
        \\{"type":"object","properties":{"target":{"type":"integer","minimum":1,"description":"A target's number from 1, in the project's order."}},"additionalProperties":false}
        ,
        .read_only = false,
    },
    .{
        .name = "step",
        .description = "Steps the stopped thread: into calls, over them, or out of the function; by source lines or instructions, as RIPTIDE steps where unit is left out. The user is asked first unless they allowed agents to control the debugger.",
        .input_schema =
        \\{"type":"object","properties":{"kind":{"type":"string","enum":["into","over","out"]},"unit":{"type":"string","enum":["line","instruction"]}},"required":["kind"],"additionalProperties":false}
        ,
        .read_only = false,
    },
    .{ .name = "halt", .description = "Stops the running debugged programs where they are. The user is asked first unless they allowed agents to control the debugger.", .read_only = false },
    .{ .name = "kill", .description = "Ends every debugged program. The user is asked first unless they allowed agents to control the debugger.", .read_only = false },
    .{
        .name = "write_value",
        .description = "Writes a value where an expression is in the stopped program: a number, an enumerator, quoted text for an array of characters, or an address for a pointer, as a watch's value is edited. The user is asked first unless they allowed agents to control the debugger.",
        .input_schema =
        \\{"type":"object","properties":{"expression":{"type":"string"},"value":{"type":"string"},"frame":{"type":"integer","minimum":0}},"required":["expression","value"],"additionalProperties":false}
        ,
        .read_only = false,
    },
    .{
        .name = "write_memory",
        .description = "Writes bytes, given in hexadecimal, at an address of the stopped program's memory; at most 4096. The user is asked first unless they allowed agents to control the debugger.",
        .input_schema =
        \\{"type":"object","properties":{"address":{"type":"string","description":"An address or an expression."},"bytes":{"type":"string","description":"Hexadecimal, two digits a byte; spaces are passed over."}},"required":["address","bytes"],"additionalProperties":false}
        ,
        .read_only = false,
    },
};

const Fn = *const fn (fr: *Frame, arena: Allocator, req: Request, args: *tools.Args) Allocator.Error!Reply;

const table = [_]struct { []const u8, Fn }{
    .{ "set_breakpoint", setBreakpoint },
    .{ "remove_breakpoint", removeBreakpoint },
    .{ "add_watch", addWatch },
    .{ "remove_watch", removeWatch },
    .{ "run", run },
    .{ "step", step },
    .{ "halt", halt },
    .{ "kill", kill },
    .{ "write_value", writeValue },
    .{ "write_memory", writeMemory },
};

/// The answer of the tool `req` names, if it is one of these.
pub fn answer(fr: *Frame, arena: Allocator, req: Request) Allocator.Error!?Reply {
    defer fr.debugger.tables.agent.release();
    var args: tools.Args = .{ .v = req.call.arguments };
    for (table) |t| if (std.mem.eql(u8, t[0], req.call.name)) return try t[1](fr, arena, req, &args);
    return null;
}

/// Null where the call goes ahead: the agents are allowed, or the user
/// said Yes to `title`; else the reply that waits for the answer, or that
/// says it was No.
fn gate(fr: *Frame, req: Request, title: []const u8, detail: []const u8) Allocator.Error!?Reply {
    if (trust.controlAllowed(fr)) return null;
    const yes = try fr.mcp.confirm(req.serial, title, detail) orelse return .asking;
    return if (yes) null else fail("The user said No in RIPTIDE.");
}

/// What a change to the project's settings answers: done, or kept until
/// the file can be written.
fn saved(result: anytype) Allocator.Error!?[]const u8 {
    _ = result catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CannotWrite => return "The change is kept until the project's settings can be written.",
    };
    return null;
}

fn done(arena: Allocator, value: anytype) Allocator.Error!Reply {
    return tools.json(arena, value);
}

fn setBreakpoint(fr: *Frame, arena: Allocator, req: Request, args: *tools.Args) Allocator.Error!Reply {
    const file = args.string("file");
    const line = args.uint("line");
    const address = args.string("address");
    const condition = args.string("condition") orelse "";
    if (try args.failure(arena)) |r| return r;
    const io = fr.io orelse return fail("No project is open.");
    const p = if (fr.projects.current) |*p| p else return fail("No project is open.");
    const d = &p.settings.debugging;
    if ((file == null) == (address == null)) return fail("Give file and line, or address.");
    // a file's path and line, or an address
    var full: []const u8 = "";
    var n: u32 = 0;
    var at: []const u8 = address orelse "";
    var found: ?usize = null;
    if (file) |f| {
        const l = line orelse return fail("line is needed with file");
        if (l == 0 or l > std.math.maxInt(u32)) return fail("line is from 1");
        n = @intCast(l);
        full = try fr.projects.absolute(arena, io, try project.debugging.absolute(arena, p.root, f));
        at = try arena.print("{s}:{d}", .{ full, n });
        found = try d.findLine(arena, p.root, full, n);
    } else {
        for (d.breakpoints.items, 0..) |b, i| if (b.condition.len == 0 and std.mem.eql(u8, b.address, at)) {
            found = i;
        };
    }
    const title = "Let the agent set a breakpoint?";
    const detail = if (condition.len == 0) at else try arena.print("{s}, if {s}", .{ at, condition });
    if (try gate(fr, req, title, detail)) |r| return r;
    var note: ?[]const u8 = null;
    const i = found orelse blk: {
        note = if (n != 0) try saved(p.toggleBreakpoint(io, full, n, 1)) else try saved(p.toggleAddressBreakpoint(io, at));
        break :blk d.breakpoints.items.len - 1;
    };
    if (condition.len != 0) note = try saved(p.setEntryField(io, .breakpoint, i, "condition", condition)) orelse note;
    fr.debugger.tables.evaluator.invalidate();
    return done(arena, .{ .number = i + 1, .already = if (found != null) true else null, .note = note });
}

fn removeBreakpoint(fr: *Frame, arena: Allocator, req: Request, args: *tools.Args) Allocator.Error!Reply {
    const n = args.uint("number") orelse 0;
    if (try args.failure(arena)) |r| return r;
    const io = fr.io orelse return fail("No project is open.");
    const p = if (fr.projects.current) |*p| p else return fail("No project is open.");
    const bps = p.settings.debugging.breakpoints.items;
    if (n == 0 or n > bps.len) return fail(try arena.print("No breakpoint {d}.", .{n}));
    const b = bps[@intCast(n - 1)];
    const where = if (b.line != 0) try arena.print("{s}:{d}", .{ b.file, b.line }) else b.address;
    if (try gate(fr, req, "Let the agent remove a breakpoint?", where)) |r| return r;
    const note = try saved(p.removeEntry(io, .breakpoint, @intCast(n - 1)));
    fr.debugger.tables.evaluator.invalidate();
    return done(arena, .{ .removed = n, .note = note });
}

fn addWatch(fr: *Frame, arena: Allocator, req: Request, args: *tools.Args) Allocator.Error!Reply {
    const expr = std.mem.trim(u8, args.string("expression") orelse "", " \t\r\n");
    if (try args.failure(arena)) |r| return r;
    if (expr.len == 0) return fail("expression is empty");
    const io = fr.io orelse return fail("No project is open.");
    const p = if (fr.projects.current) |*p| p else return fail("No project is open.");
    if (try gate(fr, req, "Let the agent add a watch?", expr)) |r| return r;
    const n = p.settings.debugging.watches.items.len;
    const note = try saved(p.setWatch(io, n, expr));
    fr.debugger.tables.evaluator.invalidate();
    return done(arena, .{ .number = n + 1, .note = note });
}

fn removeWatch(fr: *Frame, arena: Allocator, req: Request, args: *tools.Args) Allocator.Error!Reply {
    const n = args.uint("number") orelse 0;
    if (try args.failure(arena)) |r| return r;
    const io = fr.io orelse return fail("No project is open.");
    const p = if (fr.projects.current) |*p| p else return fail("No project is open.");
    const ws = p.settings.debugging.watches.items;
    if (n == 0 or n > ws.len) return fail(try arena.print("No watch {d}.", .{n}));
    if (try gate(fr, req, "Let the agent remove a watch?", ws[@intCast(n - 1)])) |r| return r;
    const note = try saved(p.removeWatch(io, @intCast(n - 1)));
    fr.debugger.tables.evaluator.invalidate();
    return done(arena, .{ .removed = n, .note = note });
}

/// Queues the Debug menu's command `name`, as its key would.
fn queue(fr: *Frame, arena: Allocator, name: []const u8, what: []const u8) Allocator.Error!Reply {
    try fr.queue.push(name, .{});
    return done(arena, .{ .started = what });
}

fn run(fr: *Frame, arena: Allocator, req: Request, args: *tools.Args) Allocator.Error!Reply {
    const target = args.uint("target");
    if (try args.failure(arena)) |r| return r;
    const d = &fr.debugger;
    if (d.running) return fail("The debugged programs are running.");
    if (d.dumps != 0 and d.live() == 0) return fail(only_dump);
    var detail: []const u8 = if (d.processes != 0) "Run the debugged programs on." else "Launch the project's targets and run them.";
    if (target) |n| {
        if (d.processes != 0) return fail("A target is launched only when nothing is debugged.");
        const p = if (fr.projects.current) |*p| p else return fail("No project is open.");
        const ts = p.settings.debugging.targets.items;
        if (n == 0 or n > ts.len) return fail(try arena.print("No target {d}.", .{n}));
        const t = &ts[@intCast(n - 1)];
        const name = std.Io.Dir.path.basename(t.executable);
        detail = if (t.gdb.len != 0) try arena.print("Connect to the gdb server at {s} and run its target, {s}.", .{ t.gdb, name }) else try arena.print("Launch {s} and run it.", .{name});
    }
    if (try gate(fr, req, "Let the agent run the debugger?", detail)) |r| return r;
    if (target) |n| try fr.queue.push("select_target", .{ .string = try arena.print("{d}", .{n}) });
    return queue(fr, arena, "run", "run");
}

fn step(fr: *Frame, arena: Allocator, req: Request, args: *tools.Args) Allocator.Error!Reply {
    const kind = args.string("kind") orelse "";
    const unit = args.string("unit");
    if (try args.failure(arena)) |r| return r;
    const by_line = if (unit) |u| std.mem.eql(u8, u, "line") else null;
    if (unit) |u| if (!std.mem.eql(u8, u, "line") and !std.mem.eql(u8, u, "instruction")) return fail("unit is line or instruction");
    const name: []const u8 = if (std.mem.eql(u8, kind, "into"))
        (if (by_line) |l| (if (l) "step_into_line" else "step_into_inst") else "step_into")
    else if (std.mem.eql(u8, kind, "over"))
        (if (by_line) |l| (if (l) "step_over_line" else "step_over_inst") else "step_over")
    else if (std.mem.eql(u8, kind, "out"))
        "step_out"
    else
        return fail("kind is into, over or out");
    if (fr.debugger.stopped == null or fr.debugger.running) return fail(not_stopped);
    if (fr.debugger.onDump()) return fail(only_dump);
    if (try gate(fr, req, "Let the agent step the debugger?", try arena.print("Step {s}.", .{kind}))) |r| return r;
    return queue(fr, arena, name, name);
}

fn halt(fr: *Frame, arena: Allocator, req: Request, args: *tools.Args) Allocator.Error!Reply {
    if (try args.failure(arena)) |r| return r;
    if (!fr.debugger.running) return fail("Nothing is running.");
    if (try gate(fr, req, "Let the agent halt the debugger?", "Stop the debugged programs where they are.")) |r| return r;
    return queue(fr, arena, "halt", "halt");
}

fn kill(fr: *Frame, arena: Allocator, req: Request, args: *tools.Args) Allocator.Error!Reply {
    if (try args.failure(arena)) |r| return r;
    if (!fr.debugger.active()) return fail("Nothing is debugged.");
    if (try gate(fr, req, "Let the agent kill the debugged programs?", "End every program the debugger has.")) |r| return r;
    return queue(fr, arena, "kill_all", "kill");
}

fn writeValue(fr: *Frame, arena: Allocator, req: Request, args: *tools.Args) Allocator.Error!Reply {
    const expr = args.string("expression") orelse "";
    const value = args.string("value") orelse "";
    const frame = args.uint("frame");
    if (try args.failure(arena)) |r| return r;
    if (fr.debugger.dap.session) |ds| return writeByAdapter(fr, ds, arena, req, expr, value, frame);
    if (fr.debugger.engine == null or fr.debugger.stopped == null) return fail(not_stopped);
    if (fr.debugger.onDump()) return fail(only_dump);
    const in = debug_tools.inputAt(fr, frame) orelse return fail(try arena.print("No frame {d} in the stopped thread's call stack.", .{frame orelse 0}));
    if (try gate(fr, req, "Let the agent write a value?", try arena.print("{s} = {s}", .{ expr, value }))) |r| return r;
    const ev = &fr.debugger.tables.agent;
    try ev.begin(in);
    const dst = try eval.bundles.evalFromString(&ev.ctx, expr);
    if (dst.msgs.max_kind != .null) return fail(try arena.print("\"{s}\" does not evaluate here.", .{expr}));
    if (!try commit_value.commit(&ev.ctx, arena, dst, value)) return fail("Could not commit value successfully.");
    fr.debugger.tables.evaluator.invalidate();
    return done(arena, .{ .written = expr });
}

/// A value written through a debug adapter: asked for, as it answers later.
fn writeByAdapter(fr: *Frame, ds: *Session, arena: Allocator, req: Request, expr: []const u8, value: []const u8, frame: ?u64) Allocator.Error!Reply {
    if (!ds.framesReady()) return fail(not_stopped);
    if (frame) |f| if (f != ds.selected) return fail("Through a debug adapter, only the selected frame's values are written.");
    if (!ds.canSetExpression(expr)) return fail("The debug adapter does not write this value.");
    if (try gate(fr, req, "Let the agent write a value?", try arena.print("{s} = {s}", .{ expr, value }))) |r| return r;
    if (!try ds.setExpression(expr, value)) return fail("The debug adapter does not write this value.");
    return done(arena, .{ .asked = expr });
}

fn writeMemory(fr: *Frame, arena: Allocator, req: Request, args: *tools.Args) Allocator.Error!Reply {
    const address = args.string("address") orelse "";
    const hex = args.string("bytes") orelse "";
    if (try args.failure(arena)) |r| return r;
    const bytes = try parseHex(arena, hex) orelse return fail("bytes is hexadecimal, two digits a byte");
    if (bytes.len == 0 or bytes.len > debug_memory.max_size) return fail("bytes is from 1 to 4096 bytes");
    const s = fr.debugger.stopped orelse return fail(not_stopped);
    if (fr.debugger.dap.session) |ds| {
        if (!ds.caps.write_memory) return fail("The debug adapter does not write memory.");
    } else if (fr.debugger.engine == null) return fail(not_stopped);
    const at = try debug_memory.addressOf(fr, address) orelse return fail(try arena.print("\"{s}\" is not an address here.", .{address}));
    if (try gate(fr, req, "Let the agent write memory?", try arena.print("{d} bytes at 0x{x}", .{ bytes.len, at }))) |r| return r;
    const ev = &fr.debugger.tables.agent;
    try ev.begin(debug_tools.inputAt(fr, null) orelse return fail(not_stopped));
    const space = Evaluator.spaceOf(Evaluator.space_kind.memory, s.process);
    if (!ev.ctx.spaceWrite(space, bytes, .{ .min = at, .max = at + bytes.len })) return fail("Could not successfully write to memory.");
    fr.debugger.tables.evaluator.invalidate();
    return done(arena, .{ .written = bytes.len, .address = try debug_tools.hex(arena, at) });
}

/// The bytes of hexadecimal `text`, spaces passed over; null where it is
/// not two digits a byte.
pub fn parseHex(arena: Allocator, text: []const u8) Allocator.Error!?[]const u8 {
    var digits: std.ArrayList(u8) = .empty;
    for (text) |ch| {
        if (std.ascii.isWhitespace(ch)) continue;
        if (!std.ascii.isHex(ch)) return null;
        try digits.append(arena, ch);
    }
    if (digits.items.len % 2 != 0) return null;
    const out = try arena.alloc(u8, digits.items.len / 2);
    return std.fmt.hexToBytes(out, digits.items) catch null;
}

test {
    _ = @import("_test/control_tools.zig");
}
