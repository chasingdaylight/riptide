//! The project's breakpoints as a debug adapter is given them: each file's
//! by `setBreakpoints` (a file whose last was taken out given none), those
//! on a function's name by `setFunctionBreakpoints` and those at an address
//! by `setInstructionBreakpoints`, where the adapter has them. The adapter's
//! IDs of them are kept, so that a stop names the project's breakpoint it
//! hit. The protocol has log messages for those in files alone; the hits
//! ignored are counted as the adapter counts them (`adapters.zig`).

const std = @import("std");
const dap = @import("rstd").dap;
const Session = @import("Session.zig");

const Allocator = std.mem.Allocator;
const Capabilities = dap.types.Capabilities;
const Names = @import("adapters.zig").Names;

/// A breakpoint of the project, by its number there from 1.
pub const Breakpoint = struct {
    /// Absolute; empty for one on a function.
    file: []const u8 = "",
    line: u32 = 0,
    /// A function's name, or an address, for one not in a file.
    function: []const u8 = "",
    condition: []const u8 = "",
    ignore_hits: u32 = 0,
    log_message: []const u8 = "",
    /// 0 for one that is not the project's (Run To Line).
    number: u64,
};

const IdNumber = struct { id: i64, number: u64 };

pub const Sent = struct {
    gpa: Allocator,
    /// What was given last, in `arena`.
    arena: std.heap.ArenaAllocator,
    list: []const Breakpoint = &.{},
    /// The files given breakpoints, in `gpa`.
    files: std.ArrayList([]u8) = .empty,
    functions_sent: bool = false,
    addresses_sent: bool = false,
    ids: std.ArrayList(IdNumber) = .empty,

    pub fn init(gpa: Allocator) Sent {
        return .{ .gpa = gpa, .arena = .init(gpa) };
    }

    pub fn deinit(self: *Sent) void {
        for (self.files.items) |f| self.gpa.free(f);
        self.files.deinit(self.gpa);
        self.ids.deinit(self.gpa);
        self.arena.deinit();
    }

    /// The project's breakpoint the adapter's `id` is.
    pub fn numberOf(self: *const Sent, id: i64) ?u64 {
        for (self.ids.items) |x| if (x.id == id) return x.number;
        return null;
    }

    /// The adapter's answer to a request that gave the breakpoints
    /// `numbers`, in order.
    pub fn answered(self: *Sent, numbers: []const u64, got: []const dap.types.Breakpoint) Allocator.Error!void {
        for (numbers, 0..) |n, i| {
            if (i >= got.len) break;
            const id = got[i].id orelse continue;
            for (self.ids.items) |*x| {
                if (x.number == n) {
                    x.id = id;
                    break;
                }
            } else try self.ids.append(self.gpa, .{ .id = id, .number = n });
        }
    }

    /// Gives the adapter what was given last again: at its start.
    pub fn resend(self: *Sent, s: *Session) Allocator.Error!void {
        try give(s, self.list, true);
    }

    fn keep(self: *Sent, list: []const Breakpoint) Allocator.Error!void {
        _ = self.arena.reset(.retain_capacity);
        const a = self.arena.allocator();
        const copy = try a.alloc(Breakpoint, list.len);
        for (copy, list) |*d, b| d.* = .{ .file = try a.dupe(u8, b.file), .line = b.line, .function = try a.dupe(u8, b.function), .condition = try a.dupe(u8, b.condition), .ignore_hits = b.ignore_hits, .log_message = try a.dupe(u8, b.log_message), .number = b.number };
        self.list = copy;
    }
};

fn same(a: []const Breakpoint, b: []const Breakpoint) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| {
        if (x.line != y.line or x.number != y.number or x.ignore_hits != y.ignore_hits or !std.mem.eql(u8, x.log_message, y.log_message)) return false;
        if (!std.mem.eql(u8, x.file, y.file) or !std.mem.eql(u8, x.function, y.function) or !std.mem.eql(u8, x.condition, y.condition)) return false;
    }
    return true;
}

/// Gives `list` where it changed since the last; kept for the start
/// before the adapter can take it.
pub fn send(s: *Session, list: []const Breakpoint) Allocator.Error!void {
    if (same(list, s.bps.list)) return;
    try s.bps.keep(list);
    if (s.configured) try give(s, s.bps.list, false);
}

/// Each file's breakpoints, a file that had some and has none given none,
/// and those on functions and at addresses.
fn give(s: *Session, list: []const Breakpoint, first: bool) Allocator.Error!void {
    const sent = &s.bps;
    var files: std.ArrayList([]u8) = .empty;
    errdefer {
        for (files.items) |f| s.gpa.free(f);
        files.deinit(s.gpa);
    }
    for (list) |b| {
        if (b.file.len == 0) continue;
        for (files.items) |f| {
            if (std.mem.eql(u8, f, b.file)) break;
        } else try files.append(s.gpa, try s.gpa.dupe(u8, b.file));
    }
    const pa = s.purposeAllocator();
    for (files.items) |f| try giveFile(s, list, f, pa);
    if (!first) for (sent.files.items) |old| {
        for (files.items) |f| {
            if (std.mem.eql(u8, f, old)) break;
        } else try s.ask(.{ .set_breakpoints = &.{} }, try s.adapter.client.setBreakpoints(s.gpa, old, &.{}));
    };
    for (sent.files.items) |f| s.gpa.free(f);
    sent.files.deinit(s.gpa);
    sent.files = files;
    if (s.caps.function_breakpoints) try giveNamed(s, list, false);
    if (s.caps.instruction_breakpoints) try giveNamed(s, list, true);
}

/// The breakpoints on functions, or those at addresses; none given where
/// none were.
fn giveNamed(s: *Session, list: []const Breakpoint, addresses: bool) Allocator.Error!void {
    const pa = s.purposeAllocator();
    const sent = if (addresses) &s.bps.addresses_sent else &s.bps.functions_sent;
    var ats: std.ArrayList(dap.Client.InstructionBreakpoint) = .empty;
    var fns: std.ArrayList(dap.Client.FunctionBreakpoint) = .empty;
    var numbers: std.ArrayList(u64) = .empty;
    for (list) |b| {
        if (b.file.len != 0 or b.function.len == 0 or isAddress(b.function) != addresses) continue;
        const condition: ?[]const u8 = if (b.condition.len == 0) null else b.condition;
        const hits = try hitCondition(s.caps, s.names, pa, b);
        if (addresses) {
            try ats.append(pa, .{ .instructionReference = b.function, .condition = condition, .hitCondition = hits });
        } else try fns.append(pa, .{ .name = b.function, .condition = condition, .hitCondition = hits });
        try numbers.append(pa, b.number);
    }
    if (numbers.items.len == 0 and !sent.*) return;
    sent.* = numbers.items.len != 0;
    const c = &s.adapter.client;
    try s.ask(.{ .set_breakpoints = numbers.items }, if (addresses)
        try c.setInstructionBreakpoints(s.gpa, ats.items)
    else
        try c.setFunctionBreakpoints(s.gpa, fns.items));
}

fn giveFile(s: *Session, list: []const Breakpoint, file: []const u8, pa: Allocator) Allocator.Error!void {
    var bps: std.ArrayList(dap.Client.SourceBreakpoint) = .empty;
    var numbers: std.ArrayList(u64) = .empty;
    for (list) |b| {
        if (!std.mem.eql(u8, b.file, file)) continue;
        try bps.append(pa, try source(s.caps, s.names, pa, b));
        try numbers.append(pa, b.number);
    }
    try s.ask(.{ .set_breakpoints = numbers.items }, try s.adapter.client.setBreakpoints(s.gpa, file, bps.items));
}

/// `b`, which is in a file, as an adapter with `caps` takes it: without its
/// log message or ignored hits where the adapter has none.
pub fn source(caps: Capabilities, names: Names, pa: Allocator, b: Breakpoint) Allocator.Error!dap.Client.SourceBreakpoint {
    return .{
        .line = b.line,
        .condition = if (b.condition.len == 0) null else b.condition,
        .hitCondition = try hitCondition(caps, names, pa, b),
        .logMessage = if (b.log_message.len == 0 or !caps.log_points) null else b.log_message,
    };
}

/// The hits `b` ignores as the adapter takes them, if it does.
fn hitCondition(caps: Capabilities, names: Names, pa: Allocator, b: Breakpoint) Allocator.Error!?[]const u8 {
    if (b.ignore_hits == 0 or !caps.hit_conditional_breakpoints) return null;
    return try pa.print("{d}", .{if (names.hits_ignored) b.ignore_hits else b.ignore_hits +| 1});
}

/// Whether a breakpoint's address is a number, which no function is named.
pub fn isAddress(text: []const u8) bool {
    return dap.types.address(text) != null;
}
