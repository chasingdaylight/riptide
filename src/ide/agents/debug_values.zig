//! The debugger's tools that give values (#462): a stopped thread's call
//! stack, and a frame's locals and registers, the project's watches and an
//! expression, as the watch tables' rows with their members to a depth.
const std = @import("std");
const eval = @import("../../debug/eval/__root__.zig");
const collections = @import("../debugger/collections.zig");
const frames = @import("../debugger/frames.zig");
const stop_values = @import("../debugger/stop_values.zig");
const text_rows = @import("../debugger/watch/text_rows.zig");
const debug_tools = @import("debug_tools.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Outcome = debug_tools.Outcome;
const fail = debug_tools.fail;

/// The most rows a call gives.
pub const max_rows = 2000;

const not_stopped = "Nothing is stopped.";

/// A row and its members, as the tools write them.
pub const Node = struct {
    name: []const u8,
    type: ?[]const u8 = null,
    value: []const u8,
    @"error": ?bool = null,
    /// It has members, deeper than asked for.
    more: ?bool = null,
    members: ?[]const Node = null,
};

pub const Query = struct {
    query: []const u8,
    frame: ?u64 = null,
    depth: u64 = 1,
    /// The watch expressions in place of the project's.
    watches: ?[]const []const u8 = null,
};

const only_selected = "Through a debug adapter, only the selected frame has values.";

const Rows = struct {
    frame: ?usize,
    values: []const Node,
    truncated: ?bool = null,
    incomplete: ?bool = null,
};

/// `q.query`'s rows in a frame, null where there is no such frame; `.later`
/// while what they read is not there yet, until the `last` try.
fn values(fr: *Frame, arena: Allocator, last: bool, q: Query) Allocator.Error!?union(enum) { later, failed: []const u8, rows: Rows } {
    var in = debug_tools.inputAt(fr, q.frame) orelse return null;
    if (q.watches) |w| in.watches = w;
    const session = fr.debugger.dap.session;
    if (session != null) if (q.frame) |f| if (f != fr.debugger.stack.selected) return .{ .failed = only_selected };
    const ev = &fr.debugger.tables.agent;
    try ev.begin(in);
    var view: eval.viz.View = .init(arena);
    // the table's errors are the interface's, though it draws nothing here
    const got = text_rows.opened(&ev.ctx, arena, &view, &ev.rules, q.query, @min(q.depth, 4), max_rows) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .{ .failed = @errorName(err) },
    };
    const waits = ev.pending or ev.stale or if (session) |ds| ds.values.waiting() else false;
    if (waits and !last) return .later;
    var i: usize = 0;
    return .{ .rows = .{
        .frame = if (fr.debugger.stopped == null) null else q.frame orelse fr.debugger.stack.selected,
        .values = try nodesAt(arena, got.rows, &i, 0),
        .truncated = if (got.truncated) true else null,
        .incomplete = if (waits) true else null,
    } };
}

/// The rows from `i.*` at `depth`, each with the rows below it.
fn nodesAt(arena: Allocator, rows_: []const text_rows.Row, i: *usize, depth: u64) Allocator.Error![]const Node {
    var out: std.ArrayList(Node) = .empty;
    while (i.* < rows_.len and rows_[i.*].depth >= depth) {
        const r = rows_[i.*];
        i.* += 1;
        if (r.depth > depth) continue;
        // the Watch view's row that adds a watch
        if (r.watch == collections.new_row_id and r.expr.len == 0) continue;
        const members = try nodesAt(arena, rows_, i, depth + 1);
        try out.append(arena, .{
            .name = try debug_tools.utf8(arena, r.expr),
            .type = if (r.type.len == 0) null else r.type,
            .value = try debug_tools.utf8(arena, r.value),
            .@"error" = if (r.is_error) true else null,
            .more = if (r.can_expand and members.len == 0) true else null,
            .members = if (members.len == 0) null else members,
        });
    }
    return out.items;
}

fn noFrame(arena: Allocator, frame: ?u64) Allocator.Error!Outcome {
    return fail(if (frame) |f| try arena.print("No frame {d} in the stopped thread's call stack.", .{f}) else not_stopped);
}

/// Locals, registers or watches: a frame's rows of `q.query`.
pub fn rows(fr: *Frame, arena: Allocator, last: bool, q: Query) Allocator.Error!Outcome {
    if (fr.debugger.stopped == null and !std.mem.eql(u8, q.query, "query:watches")) return fail(not_stopped);
    return switch (try values(fr, arena, last, q) orelse return noFrame(arena, q.frame)) {
        .later => .later,
        .failed => |name| fail(name),
        .rows => |r| debug_tools.json(arena, r),
    };
}

/// `expression` in a frame, as a watch row.
pub fn evaluate(fr: *Frame, arena: Allocator, last: bool, expression: []const u8, frame: ?u64, depth: u64) Allocator.Error!Outcome {
    if (std.mem.trim(u8, expression, " \t\r\n").len == 0) return fail("expression is empty");
    if (fr.debugger.dap.session) |ds| {
        // asked as a hover, which runs nothing in the program
        if (ds.framesReady() and try ds.hover(expression) == null) return fail("The debug adapter evaluates only names of locals for a tool, as it does not say that evaluating runs nothing.");
    }
    const got = try values(fr, arena, last, .{ .query = "query:watches", .frame = frame, .depth = depth, .watches = &.{expression} }) orelse return noFrame(arena, frame);
    return switch (got) {
        .later => .later,
        .failed => |name| fail(name),
        .rows => |r| debug_tools.json(arena, .{
            .frame = r.frame,
            .value = if (r.values.len == 0) null else r.values[0],
            .incomplete = r.incomplete,
        }),
    };
}

/// What the function that was stepped out of returned, as a watch row.
pub fn returned(fr: *Frame, arena: Allocator, last: bool) Allocator.Error!union(enum) { later, node: ?Node } {
    const got = try values(fr, arena, last, .{ .query = "query:watches", .frame = 0, .watches = &.{stop_values.returned_name} }) orelse return .{ .node = null };
    return switch (got) {
        .later => .later,
        .failed => .{ .node = null },
        // a type without debug information gives an error
        .rows => |r| .{ .node = if (r.values.len == 0 or r.values[0].@"error" != null) null else r.values[0] },
    };
}

const StackFrame = struct {
    index: usize,
    function: ?[]const u8,
    module: ?[]const u8,
    file: ?[]const u8 = null,
    line: ?u32 = null,
    address: []const u8,
    /// How deep in inlined functions; null for a frame of its own.
    inline_depth: ?u64 = null,
};

/// The call stack of the selected thread, or of thread `thread` by its ID.
pub fn callStack(fr: *Frame, arena: Allocator, last: bool, thread: ?u64) Allocator.Error!Outcome {
    const d = &fr.debugger;
    const s = d.stopped orelse return fail(not_stopped);
    var list = d.stack.rows;
    var done = d.stack.done;
    var selected: ?usize = d.stack.selected;
    var id: ?u64 = null;
    if (thread) |want| {
        const es = try debug_tools.entities(fr);
        const t = for (es) |*e| {
            if (e.schema == .thread and e.os_id == want) break e;
        } else return fail(try arena.print("No thread {d}.", .{want}));
        id = t.os_id;
        if (!t.handle.eql(s.thread)) {
            if (d.dap.session != null) return fail("Through a debug adapter, only the selected thread has a call stack.");
            const e = if (d.engine) |*x| x else return fail(not_stopped);
            const got = try frames.rowsOf(e, arena, t.process, t.handle, false);
            list = got.rows;
            done = got.complete and !got.stale;
            selected = null;
        }
    } else for (try debug_tools.entities(fr)) |e| if (e.handle.eql(s.thread)) {
        id = e.os_id;
    };
    if (!done and !last) return .later;
    const out = try arena.alloc(StackFrame, list.len);
    for (list, out, 0..) |r, *o, i| {
        const p = r.place;
        o.* = .{
            .index = i,
            .function = if (p.procedure.len == 0) null else p.procedure,
            .module = if (p.module.len == 0) null else p.module,
            .address = try debug_tools.hex(arena, r.vaddr),
            .inline_depth = if (r.inline_depth == 0) null else r.inline_depth,
        };
        if (p.line != 0) {
            o.file = p.file;
            o.line = p.line;
        }
    }
    return debug_tools.json(arena, .{
        .thread = id,
        .selected_frame = selected,
        .frames = out,
        .incomplete = if (done) null else true,
    });
}
