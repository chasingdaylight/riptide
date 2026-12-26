//! The debugger's own state as data (#787): its engine goes over as it is
//! (`running.zig`), with the debuggees, and what the interface knew of them
//! is written: whether they run, the last stop and the frame selected, and
//! what is expanded in the watch tables. Values, call stacks and
//! disassemblies are read from the engine again. No commands or messages
//! wait at a reload (`settled.zig`), and no debug adapter runs.

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const eval = @import("../../debug/eval/__root__.zig");
const own = @import("own.zig").own;
const running = @import("running.zig");
const selection = @import("../debugger/selection.zig");
const stepping = @import("../debugger/stepping.zig");
const Debugger = @import("../debugger/Debugger.zig");

const Allocator = std.mem.Allocator;
const Key = @FieldType(eval.viz.View.ExpandNode, "key");
const MsgId = debug.engine.MsgId;

/// A node of a tree expanded, or with one expanded in it.
pub const Node = struct { parent: Key = .{}, key: Key = .{}, expanded: bool = true };

/// What is expanded in the table of tab `tab`, a node before those in it.
pub const Table = struct { tab: u64 = 0, nodes: []const Node = &.{} };

pub const Saved = struct {
    next_msg_id: MsgId = 1,
    running: bool = false,
    run_state: bool = false,
    soft_halt_issued: bool = false,
    processes: u32 = 0,
    dumps: u32 = 0,
    last_stop: ?debug.engine.Event = null,
    stopped: ?Debugger.Stopped = null,
    thread_wait: ?selection.Wait = null,
    attach_id: MsgId = 0,
    attaching: bool = false,
    detach_id: MsgId = 0,
    detaching: bool = false,
    dump_id: MsgId = 0,
    opening_dump: bool = false,
    dump_path: []const u8 = "",
    place_pending: bool = false,
    place_new: bool = false,
    place_quiet: bool = false,
    place_frame: bool = false,
    place_none: bool = false,
    frame: usize = 0,
    run_hash: u64 = 0,
    launch_error: []const u8 = "",
    run_to_file: []const u8 = "",
    run_to_line: u32 = 0,
    run_to_vaddr: u64 = 0,
    launch_after_build: bool = false,
    launch_into: bool = false,
    launch_only: ?usize = null,
    last_run_kind: Debugger.RunKind = .run,
    last_run_traps: []const debug.engine.Trap = &.{},
    prefer_disasm: bool = false,
    into: ?stepping.Into = null,
    into_call: u64 = 0,
    returns: ?debug.engine.returned.Expected = null,
    returned: ?debug.engine.returned.Returned = null,
    output: []const u8 = "",
    tables: []const Table = &.{},

    pub fn take(giver: *running.Giver, d: *const Debugger) Allocator.Error!Saved {
        const arena = giver.arena;
        giver.engine = d.engine;
        giver.exe = d.dap.own.exe;
        giver.symbols_dir = d.dap.own.symbols_dir;
        var tables: std.ArrayList(Table) = .empty;
        var it = d.tables.views.iterator();
        while (it.next()) |e| {
            var nodes: std.ArrayList(Node) = .empty;
            var all = e.value_ptr.*.nodes.valueIterator();
            while (all.next()) |n| if (n.*.parent == null) try takeNodes(arena, &nodes, n.*, .{});
            if (nodes.items.len != 0) try tables.append(arena, .{ .tab = e.key_ptr.*, .nodes = nodes.items });
        }
        var out: Saved = .{
            .frame = d.stack.selected,
            .dump_path = d.dump_path.items,
            .launch_error = d.launch_error.items,
            .run_to_file = d.run_to_file.items,
            .last_run_traps = d.last_run_traps.items,
            .output = d.output.items,
            .tables = tables.items,
        };
        inline for (plain) |name| @field(out, name) = @field(d, name);
        return out;
    }

    pub fn put(self: *const Saved, taker: *running.Taker, d: *Debugger) running.Error!void {
        d.engine = taker.engine();
        d.dap.own = .{ .exe = taker.handles.exe, .symbols_dir = taker.handles.symbols_dir };
        const gpa = d.gpa;
        inline for (plain) |name| @field(d, name) = @field(self, name);
        const a = d.stop_arena.allocator();
        d.last_stop = try own(a, self.last_stop);
        d.stopped = try own(a, self.stopped);
        d.thread_wait = try own(a, self.thread_wait);
        try d.dump_path.appendSlice(gpa, self.dump_path);
        try d.launch_error.appendSlice(gpa, self.launch_error);
        try d.run_to_file.appendSlice(gpa, self.run_to_file);
        try d.last_run_traps.appendSlice(gpa, self.last_run_traps);
        try d.output.appendSlice(gpa, self.output);
        if (d.stopped != null) d.stack.reset();
        d.stack.selected = self.frame;
        for (self.tables) |t| {
            const view = try d.tables.view(t.tab);
            for (t.nodes) |n| try view.setExpansion(n.parent, n.key, true);
            for (t.nodes) |n| if (!n.expanded) try view.setExpansion(n.parent, n.key, false);
        }
    }

    /// The fields that are the debugger's of the same name.
    const plain = [_][]const u8{
        "next_msg_id",   "running",    "run_state", "soft_halt_issued", "processes",    "dumps",              "last_stop",     "stopped",     "thread_wait",
        "attach_id",     "attaching",  "detach_id", "detaching",        "dump_id",      "opening_dump",       "place_pending", "place_new",   "place_quiet",
        "place_frame",   "place_none", "run_hash",  "run_to_line",      "run_to_vaddr", "launch_after_build", "launch_into",   "launch_only", "last_run_kind",
        "prefer_disasm", "into",       "into_call", "returns",          "returned",
    };
};

fn takeNodes(arena: Allocator, out: *std.ArrayList(Node), n: *const eval.viz.View.ExpandNode, parent: Key) Allocator.Error!void {
    try out.append(arena, .{ .parent = parent, .key = n.key, .expanded = n.expanded });
    var it = n.first;
    while (it) |c| : (it = c.next) try takeNodes(arena, out, c, n.key);
}
