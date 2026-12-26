//! The debugger's tools that read the stopped program's memory (#462):
//! bytes as hexadecimal lines, and instructions with their source lines,
//! read from the engine's caches, or a debug adapter's, without waiting.
const std = @import("std");
const rstd = @import("rstd");
const debug = @import("../../debug/__root__.zig");
const memory_view = @import("../debugger/memory/view.zig");
const place = @import("../debugger/place.zig");
const sources = @import("../debugger/disasm/sources.zig");
const spaces = @import("../debugger/spaces.zig");
const debug_tools = @import("debug_tools.zig");
const Engine = @import("../debugger/Engine.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Outcome = debug_tools.Outcome;
const fail = debug_tools.fail;
const disasm_text = debug.disasm.text;

pub const max_size = 4096;
pub const max_count = 200;
/// The longest x64 instruction.
const max_inst = 15;
/// How far before an address its procedure's start is read from, and the
/// most instructions shown before the address.
const max_lead = 4096;
const lead_insts = 8;

const not_stopped = "Nothing is stopped.";
const no_memory = "The debug adapter does not read memory.";

/// The address `expr` evaluates to in the selected frame; null where it
/// does not.
pub fn addressOf(fr: *Frame, expr: []const u8) Allocator.Error!?u64 {
    const in = debug_tools.inputAt(fr, null) orelse return null;
    const ev = &fr.debugger.tables.agent;
    try ev.begin(in);
    const r = try memory_view.viewRange(&ev.ctx, expr, 1);
    if (r.min == memory_view.whole.min and r.max == memory_view.whole.max) return null;
    return r.min;
}

fn notAddress(arena: Allocator, expr: []const u8) Allocator.Error!Outcome {
    return fail(try arena.print("\"{s}\" is not an address here.", .{expr}));
}

/// The memory of a debug adapter, where one debugs.
fn dapMemory(fr: *Frame) error{NotRead}!?*debug.dap.Memory {
    const ds = fr.debugger.dap.session orelse return null;
    return if (ds.caps.read_memory) &ds.memory else error.NotRead;
}

/// `size` bytes at `address`.
pub fn read(fr: *Frame, arena: Allocator, last: bool, address: []const u8, size: u64) Allocator.Error!Outcome {
    if (size == 0 or size > max_size) return fail("size is from 1 to 4096");
    const d = &fr.debugger;
    const s = d.stopped orelse return fail(not_stopped);
    const m = dapMemory(fr) catch return fail(no_memory);
    const engine: ?*Engine = if (m != null) null else if (d.engine) |*x| x else return fail(not_stopped);
    const at = try addressOf(fr, address) orelse return notAddress(arena, address);
    const got = try spaces.slice(engine, m, arena, s.process, at, at +| size);
    if (got.stale and !last) return .later;
    return debug_tools.json(arena, .{
        .address = try debug_tools.hex(arena, at),
        .size = size,
        .lines = try hexLines(arena, at, size, got.data, got.byte_bad_flags),
        .incomplete = if (got.stale) true else null,
    });
}

/// `size` bytes from `base` as lines of 16: the address, the bytes in
/// hexadecimal, `??` for one that `bad` marks or `data` lacks, and their
/// text, `.` for a byte that is not printable.
pub fn hexLines(arena: Allocator, base: u64, size: u64, data: []const u8, bad: []const u64) Allocator.Error![]const []const u8 {
    const n: usize = @intCast(size);
    var out: std.ArrayList([]const u8) = .empty;
    var line: std.ArrayList(u8) = .empty;
    var start: usize = 0;
    while (start < n) : (start += 16) {
        line.clearRetainingCapacity();
        try line.print(arena, "0x{x:0>16} ", .{base +% start});
        const end = @min(start + 16, n);
        for (start..start + 16) |i| {
            if (i >= end) {
                try line.appendSlice(arena, "   ");
            } else if (byteOf(data, bad, i)) |b| {
                try line.print(arena, " {x:0>2}", .{b});
            } else try line.appendSlice(arena, " ??");
        }
        try line.appendSlice(arena, "  ");
        for (start..end) |i| {
            const b = byteOf(data, bad, i) orelse '?';
            try line.append(arena, if (std.ascii.isPrint(b)) b else '.');
        }
        try out.append(arena, try arena.dupe(u8, line.items));
    }
    return out.items;
}

fn byteOf(data: []const u8, bad: []const u64, i: usize) ?u8 {
    if (i >= data.len) return null;
    if (i / 64 < bad.len and bad[i / 64] & (@as(u64, 1) << @intCast(i % 64)) != 0) return null;
    return data[i];
}

const Line = struct {
    address: ?[]const u8 = null,
    instruction: ?[]const u8 = null,
    /// A source file's name or line, before the instructions it made.
    source: ?[]const u8 = null,
    /// The address asked for, or the selected frame's instruction.
    here: ?bool = null,
};

/// `count` instructions from `address`, or from the selected frame's
/// instruction, with a few of its procedure's before it.
pub fn disassemble(fr: *Frame, arena: Allocator, last: bool, address: ?[]const u8, count: u64) Allocator.Error!Outcome {
    if (count == 0 or count > max_count) return fail("count is from 1 to 200");
    const d = &fr.debugger;
    const s = d.stopped orelse return fail(not_stopped);
    const m = dapMemory(fr) catch return fail(no_memory);
    // an adapter's code has no debug info here
    const engine: ?*Engine = if (m != null) null else if (d.engine) |*x| x else return fail(not_stopped);
    const at = if (address) |expr|
        try addressOf(fr, expr) orelse return notAddress(arena, expr)
    else if (d.stack.selectedRow()) |r| r.vaddr else s.vaddr;
    const mod = if (engine) |e| try place.moduleOf(e, arena, s.process, at) else null;
    var access: ?rstd.artifact.Access = if (engine) |e| .init(e.ctrl.gpa) else null;
    defer if (access) |*x| if (engine) |e| x.close(e.ctrl.io);
    var rdi: ?*const rstd.rdi.Parsed = null;
    var waits = false;
    if (engine) |e| if (access) |*x| if (mod) |md| if (!md.key.isZero()) {
        rdi = try e.di.rdiFromKey(x, md.key, false, 0);
        waits = rdi == null and e.di.loadState(md.key) == .loading;
    };
    const lo = leadStart(rdi, if (mod) |md| md.base else 0, at);
    const code = try spaces.slice(engine, m, arena, s.process, lo, at +| count * max_inst);
    waits = waits or code.stale;
    if (waits and !last) return .later;
    var files: sources.Files = .{ .io = fr.io, .arena = arena };
    var params: disasm_text.Params = .{
        .vaddr = lo,
        .arch = if (d.dap.session) |ds| ds.arch else if (engine) |e| e.ctrl.archOf(s.process) else .x64,
        .style_flags = .{ .source_files_names = true, .source_lines = true, .symbol_names = true },
        .base_vaddr = if (mod) |md| md.base else 0,
        .rdi = rdi,
    };
    const bytes = spaces.readable(code);
    var lines = try instructions(arena, try disasm_text.fromCode(arena, params, bytes, files.sources()), lo, at, count);
    // the bytes before `at` are not instructions that lead to it: from `at` alone
    if (lines.len == 0 and at - lo < bytes.len) {
        params.vaddr = at;
        lines = try instructions(arena, try disasm_text.fromCode(arena, params, bytes[@intCast(at - lo)..], files.sources()), at, at, count);
    }
    if (lines.len == 0) return fail(try arena.print("No code can be read at 0x{x}.", .{at}));
    return debug_tools.json(arena, .{
        .address = try debug_tools.hex(arena, at),
        .module = if (mod) |md| md.name else null,
        .lines = lines,
        .incomplete = if (waits) true else null,
    });
}

/// Where the instructions before `at` are decoded from: its procedure's
/// start, where the debug info has it and it is near; else `at` itself, as
/// the bytes before it may not be instructions that lead to it.
fn leadStart(r: ?*const rstd.rdi.Parsed, base: u64, at: u64) u64 {
    const p = r orelse return at;
    if (at < base) return at;
    const voff = at - base;
    const first = p.firstVoffFromProcedure(p.procedureFromVoff(voff));
    if (first == 0 or first > voff or voff - first > max_lead) return at;
    return base + first;
}

/// The lines of `info`, the code at `lo`, from a few instructions before
/// `at` to `count` from it; none where no instruction starts at `at`.
pub fn instructions(arena: Allocator, info: disasm_text.Info, lo: u64, at: u64, count: u64) Allocator.Error![]const Line {
    const off = at - lo;
    var first: ?usize = null;
    for (info.lines, 0..) |l, i| if (!l.flags.decorative and l.code_off == off) {
        first = i;
        break;
    };
    const start = first orelse return &.{};
    // a few instructions before, with their source lines
    var begin = start;
    var before: usize = 0;
    while (begin > 0 and before < lead_insts) {
        begin -= 1;
        if (!info.lines[begin].flags.decorative) before += 1;
    }
    var out: std.ArrayList(Line) = .empty;
    var after: u64 = 0;
    for (info.lines[begin..], begin..) |l, i| {
        const text = info.lineText(i);
        if (l.flags.decorative) {
            if (after >= count) break;
            try out.append(arena, .{ .source = try debug_tools.utf8(arena, text) });
            continue;
        }
        if (i >= start) {
            if (after >= count) break;
            after += 1;
        }
        try out.append(arena, .{
            .address = try debug_tools.hex(arena, lo + l.code_off),
            .instruction = try debug_tools.utf8(arena, text),
            .here = if (i == start) true else null,
        });
    }
    return out.items;
}
