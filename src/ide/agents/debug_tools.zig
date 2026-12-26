//! The debugger's state as tools on RIPTIDE's MCP server (#462), for any
//! agent and without asking: none changes anything, and the evaluator
//! never calls into the debuggee. Values come from a scope of the
//! evaluator made for the call at the end of a frame's build; a call whose
//! memory or debug info is not there yet is asked again at the next frame
//! (`.later`) until the server's last try, which answers with what
//! there is, marked `incomplete`.
const std = @import("std");
const rstd = @import("rstd");
const debug = @import("../../debug/__root__.zig");
const commands = @import("../debugger/commands.zig");
const snapshot = @import("../debugger/snapshot.zig");
const watch_views = @import("../debugger/watch/views.zig");
const debug_memory = @import("debug_memory.zig");
const debug_values = @import("debug_values.zig");
const Frame = @import("../Frame.zig");
const tools = @import("tools.zig");

const Allocator = std.mem.Allocator;
const Server = rstd.mcp.Server;
const Tool = Server.Tool;
const Value = std.json.Value;
const Answer = tools.Answer;
const Request = tools.Request;
const Evaluator = @import("../debugger/Evaluator.zig");

pub const Outcome = tools.Reply;
pub const json = tools.json;
pub const fail = tools.fail;

const frame_arg =
    \\"frame":{"type":"integer","minimum":0,"description":"The frame of the stopped thread's call stack, from 0; the one selected in RIPTIDE when left out."}
;
const depth_arg =
    \\"depth":{"type":"integer","minimum":0,"maximum":4,"description":"How many levels of members to give; 1 when left out."}
;

pub const list = [_]Tool{
    .{ .name = "debug_status", .description = "Whether RIPTIDE's debugger has a program: nothing, running, or stopped and why (a breakpoint, the end of a step, an exception with its code and address, and what a C++ one threw, a halt), what a function returned after a step out of it, the thread that stopped and where, and the frame selected." },
    .{ .name = "threads", .description = "The debugged programs' threads: each one's ID, name and process, whether it is frozen, and which is selected." },
    .{
        .name = "call_stack",
        .description = "A stopped thread's call stack, the innermost frame first: each frame's function, module, file and line, and address; an inlined function is a frame of its own before the one it is inlined into, as the Call Stack view shows them.",
        .input_schema =
        \\{"type":"object","properties":{"thread":{"type":"integer","description":"A thread's ID, as threads gives it; the selected thread when left out."}},"additionalProperties":false}
        ,
    },
    .{
        .name = "locals",
        .description = "A frame's local variables: each one's name, type and value, with members to the depth asked for.",
        .input_schema = "{\"type\":\"object\",\"properties\":{" ++ frame_arg ++ "," ++ depth_arg ++ "},\"additionalProperties\":false}",
    },
    .{
        .name = "evaluate",
        .description = "An expression evaluated in a frame, as a row of the Watch view: its type, value and members. Nothing in the program is called or changed.",
        .input_schema = "{\"type\":\"object\",\"properties\":{\"expression\":{\"type\":\"string\"}," ++ frame_arg ++ "," ++ depth_arg ++ "},\"required\":[\"expression\"],\"additionalProperties\":false}",
    },
    .{
        .name = "watches",
        .description = "The project's watch expressions, as the Watch view shows them in the selected frame: each one's type and value, with members to the depth asked for.",
        .input_schema = "{\"type\":\"object\",\"properties\":{" ++ depth_arg ++ "},\"additionalProperties\":false}",
    },
    .{
        .name = "registers",
        .description = "A frame's registers and their values.",
        .input_schema = "{\"type\":\"object\",\"properties\":{" ++ frame_arg ++ "},\"additionalProperties\":false}",
    },
    .{
        .name = "read_memory",
        .description = "At most 4096 bytes of the stopped program's memory, as hexadecimal lines of 16 bytes with their text; a byte that cannot be read is ??.",
        .input_schema =
        \\{"type":"object","properties":{"address":{"type":"string","description":"An address or an expression, evaluated in the selected frame, such as 0x7ff6a0b01000, &buffer or rsp."},"size":{"type":"integer","minimum":1,"maximum":4096,"description":"How many bytes; 256 when left out."}},"required":["address"],"additionalProperties":false}
        ,
    },
    .{
        .name = "disassemble",
        .description = "The instructions at an address, with the source lines they come from where the debug info has them.",
        .input_schema =
        \\{"type":"object","properties":{"address":{"type":"string","description":"An address or an expression; the selected frame's instruction when left out."},"count":{"type":"integer","minimum":1,"maximum":200,"description":"How many instructions; 32 when left out."}},"additionalProperties":false}
        ,
    },
    .{ .name = "modules", .description = "The modules the debugged programs loaded: each one's path, address range, and debug info with how far it has loaded." },
    .{ .name = "breakpoints", .description = "The project's breakpoints: each one's place or address, condition, label, whether it is enabled, and how many times this run stopped at it." },
    .{
        .name = "debug_output",
        .description = "The last of what the debugged programs wrote, to the debugger or on their console, since the first of them started.",
        .input_schema =
        \\{"type":"object","properties":{"max_bytes":{"type":"integer","minimum":1,"maximum":65536,"description":"How much of the end; 16384 when left out."}},"additionalProperties":false}
        ,
    },
};

/// The answer of the tool `req` names, if it is one of these.
pub fn answer(fr: *Frame, arena: Allocator, req: Request) Allocator.Error!?Outcome {
    defer fr.debugger.tables.agent.release();
    const name = req.call.name;
    var args: tools.Args = .{ .v = req.call.arguments };
    const out: Outcome = if (std.mem.eql(u8, name, "debug_status"))
        try status(fr, arena, req.last)
    else if (std.mem.eql(u8, name, "threads"))
        try json(arena, try threads(fr, arena))
    else if (std.mem.eql(u8, name, "modules"))
        try json(arena, try modules(fr, arena))
    else if (std.mem.eql(u8, name, "breakpoints"))
        try json(arena, try breakpoints(fr, arena))
    else if (std.mem.eql(u8, name, "debug_output"))
        try json(arena, try output(fr, arena, args.uint("max_bytes") orelse 16 << 10))
    else if (std.mem.eql(u8, name, "call_stack"))
        try debug_values.callStack(fr, arena, req.last, args.uint("thread"))
    else if (std.mem.eql(u8, name, "locals"))
        try debug_values.rows(fr, arena, req.last, .{ .query = "query:locals", .frame = args.uint("frame"), .depth = args.uint("depth") orelse 1 })
    else if (std.mem.eql(u8, name, "evaluate"))
        try debug_values.evaluate(fr, arena, req.last, args.string("expression") orelse "", args.uint("frame"), args.uint("depth") orelse 1)
    else if (std.mem.eql(u8, name, "watches"))
        try debug_values.rows(fr, arena, req.last, .{ .query = "query:watches", .depth = args.uint("depth") orelse 1 })
    else if (std.mem.eql(u8, name, "registers"))
        try debug_values.rows(fr, arena, req.last, .{ .query = "query:registers", .frame = args.uint("frame"), .depth = 0 })
    else if (std.mem.eql(u8, name, "read_memory"))
        try debug_memory.read(fr, arena, req.last, args.string("address") orelse "", args.uint("size") orelse 256)
    else if (std.mem.eql(u8, name, "disassemble"))
        try debug_memory.disassemble(fr, arena, req.last, args.string("address"), args.uint("count") orelse 32)
    else
        return null;
    if (args.bad) |b| return fail(try arena.print("{s} is {s}", .{ b.name, b.want }));
    return out;
}

/// An address as the tools write it.
pub fn hex(arena: Allocator, v: u64) Allocator.Error![]const u8 {
    return arena.print("0x{x}", .{v});
}

/// Text made valid UTF-8 for JSON, a bad byte made U+FFFD.
pub fn utf8(arena: Allocator, bytes: []const u8) Allocator.Error![]const u8 {
    if (std.unicode.utf8ValidateSlice(bytes)) return bytes;
    return arena.print("{f}", .{std.unicode.fmtUtf8(bytes)});
}

/// The processes, threads and modules the engine or a debug adapter has,
/// copied.
pub fn entities(fr: *Frame) Allocator.Error![]const snapshot.Entity {
    const ev = &fr.debugger.tables.agent;
    try ev.begin(.{ .entity_engine = if (fr.debugger.dap.session != null) null else if (fr.debugger.engine) |*e| e else null, .entities = fr.debugger.entities });
    return ev.entities;
}

const Stop = struct {
    reason: []const u8,
    explanation: []const u8,
    thread: ?u64 = null,
    address: ?[]const u8 = null,
    function: ?[]const u8 = null,
    module: ?[]const u8 = null,
    file: ?[]const u8 = null,
    line: ?u32 = null,
    exception_code: ?[]const u8 = null,
    /// The number of the bug check that a kernel dump is of.
    bug_check: ?[]const u8 = null,
    /// The type a C++ exception threw, and the text of a `std::exception`;
    /// `debug_evaluate` has the object as `$exception`.
    exception_type: ?[]const u8 = null,
    exception_message: ?[]const u8 = null,
    /// What the function that was stepped out of returned; `evaluate` has it
    /// as `$returned`.
    returned: ?debug_values.Node = null,
    /// The breakpoint stopped at, by its number from 1 in `breakpoints`.
    breakpoint: ?u64 = null,
};

const Status = struct {
    state: []const u8,
    processes: u32,
    stop: ?Stop = null,
    selected_frame: ?usize = null,
    launch_error: ?[]const u8 = null,
};

fn status(fr: *Frame, arena: Allocator, last: bool) Allocator.Error!Outcome {
    var out = try state(fr, arena);
    if (out.stop) |*stop| if (fr.debugger.returned != null) switch (try debug_values.returned(fr, arena, last)) {
        .later => return .later,
        .node => |n| stop.returned = n,
    };
    return json(arena, out);
}

fn state(fr: *Frame, arena: Allocator) Allocator.Error!Status {
    const d = &fr.debugger;
    const err: ?[]const u8 = if (d.launch_error.items.len != 0) try utf8(arena, d.launch_error.items) else null;
    if (d.running) return .{ .state = "running", .processes = d.processes, .launch_error = err };
    if (d.processes == 0) return .{ .state = "none", .processes = 0, .launch_error = err };
    var out: Status = .{ .state = "stopped", .processes = d.processes, .launch_error = err };
    const ev = d.last_stop orelse return out;
    var stop: Stop = .{ .reason = reasonOf(ev.cause), .explanation = try utf8(arena, try commands.stopWhy(arena, ev)) };
    if (ev.cause == .interrupted_by_exception and ev.exception_code != 0) stop.exception_code = try arena.print("0x{x}", .{ev.exception_code});
    if (ev.cause == .interrupted_by_bug_check) stop.bug_check = try arena.print("0x{x}", .{ev.exception_code});
    if (ev.thrown.type_name.len != 0) stop.exception_type = try utf8(arena, ev.thrown.type_name);
    if (ev.thrown.message.len != 0) stop.exception_message = try utf8(arena, ev.thrown.message);
    if (ev.cause == .user_breakpoint) stop.breakpoint = ev.u64_code;
    if (d.stopped) |s| {
        for (try entities(fr)) |e| if (e.handle.eql(s.thread)) {
            stop.thread = e.os_id;
        };
        stop.address = try hex(arena, s.vaddr);
        if (s.place) |p| {
            if (p.procedure.len != 0) stop.function = p.procedure;
            if (p.module.len != 0) stop.module = p.module;
            if (p.line != 0) {
                stop.file = p.file;
                stop.line = p.line;
            }
        }
        out.selected_frame = d.stack.selected;
    }
    out.stop = stop;
    return out;
}

fn reasonOf(cause: debug.engine.EventCause) []const u8 {
    return switch (cause) {
        .user_breakpoint => "breakpoint",
        .entry_point => "entry_point",
        .interrupted_by_exception => "exception",
        .interrupted_by_bug_check => "bug_check",
        .interrupted_by_trap => "trap",
        .interrupted_by_halt => "halt",
        .@"error" => "error",
        .finished => "step",
        .null => "unknown",
    };
}

const Thread = struct { id: u64, name: []const u8, process: u64, frozen: bool, selected: bool };

fn threads(fr: *Frame, arena: Allocator) Allocator.Error!struct { threads: []const Thread } {
    const es = try entities(fr);
    var out: std.ArrayList(Thread) = .empty;
    const sel: ?debug.engine.Handle = if (fr.debugger.stopped) |s| s.thread else null;
    for (es) |e| {
        if (e.schema != .thread) continue;
        const p = snapshot.entityOf(es, e.process);
        try out.append(arena, .{
            .id = e.os_id,
            .name = try utf8(arena, e.name),
            .process = if (p) |x| x.os_id else 0,
            .frozen = e.frozen,
            .selected = if (sel) |h| h.eql(e.handle) else false,
        });
    }
    return .{ .threads = out.items };
}

const Module = struct { path: []const u8, process: u64, base: []const u8, end: []const u8, debug_info: ?[]const u8, debug_info_state: []const u8 };

fn modules(fr: *Frame, arena: Allocator) Allocator.Error!struct { modules: []const Module } {
    const es = try entities(fr);
    var out: std.ArrayList(Module) = .empty;
    for (es) |e| {
        if (e.schema != .module) continue;
        const p = snapshot.entityOf(es, e.process);
        try out.append(arena, .{
            .path = try utf8(arena, e.name),
            .process = if (p) |x| x.os_id else 0,
            .base = try hex(arena, e.vaddr_range[0]),
            .end = try hex(arena, e.vaddr_range[1]),
            .debug_info = if (e.dbg_path.len != 0) try utf8(arena, e.dbg_path) else null,
            .debug_info_state = @tagName(e.dbg_state),
        });
    }
    return .{ .modules = out.items };
}

const Breakpoint = struct {
    number: usize,
    label: ?[]const u8,
    file: ?[]const u8,
    line: ?u32,
    address: ?[]const u8,
    condition: ?[]const u8,
    enabled: bool,
    hit_count: u64,
};

fn nonEmpty(s: []const u8) ?[]const u8 {
    return if (s.len == 0) null else s;
}

fn breakpoints(fr: *Frame, arena: Allocator) Allocator.Error!struct { breakpoints: []const Breakpoint } {
    const p = if (fr.projects.current) |*p| p else return .{ .breakpoints = &.{} };
    const bps = p.settings.debugging.breakpoints.items;
    const out = try arena.alloc(Breakpoint, bps.len);
    for (bps, out, 1..) |b, *o, n| o.* = .{
        .number = n,
        .label = nonEmpty(b.label),
        .file = nonEmpty(b.file),
        .line = if (b.line == 0) null else b.line,
        .address = nonEmpty(b.address),
        .condition = nonEmpty(b.condition),
        .enabled = b.enabled,
        .hit_count = b.hit_count,
    };
    return .{ .breakpoints = out };
}

fn output(fr: *Frame, arena: Allocator, max: u64) Allocator.Error!struct { text: []const u8, truncated: bool } {
    const all = fr.debugger.output.items;
    const n: usize = @intCast(@min(max, all.len));
    return .{ .text = try utf8(arena, all[all.len - n ..]), .truncated = n < all.len };
}

/// What a scope for the tools is made from: the views' for the selected
/// frame, or frame `frame` of the stopped thread's call stack; null where
/// there is no such frame.
pub fn inputAt(fr: *Frame, frame: ?u64) ?Evaluator.Input {
    var in = watch_views.inputOf(fr);
    const i = frame orelse return in;
    const rows = fr.debugger.stack.rows;
    if (fr.debugger.stopped == null or i >= rows.len) return null;
    in.regs = rows[@intCast(i)].regs;
    in.cfa = rows[@intCast(i)].cfa;
    in.callers = rows[@intCast(i)..];
    in.returned = watch_views.returnedAt(fr, &rows[@intCast(i)]);
    return in;
}

test {
    _ = @import("_test/debug_tools.zig");
}
