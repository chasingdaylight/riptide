//! The debugger's tools that read the stopped program's memory (#462):
//! bytes as hexadecimal lines, and instructions with their source lines,
//! read from the engine's caches without waiting.
// cspell:ignore vaddr voff
const std = @import("std");
const rstd = @import("rstd");
const debug = @import("../../debug/__root__.zig");
const memory_view = @import("../debugger/memory/view.zig");
const place = @import("../debugger/place.zig");
const sources = @import("../debugger/disasm/sources.zig");
const debug_tools = @import("debug_tools.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Outcome = debug_tools.Outcome;
const fail = debug_tools.fail;
const memory = debug.engine.memory;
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

/// `size` bytes at `address`.
pub fn read(fr: *Frame, arena: Allocator, last: bool, address: []const u8, size: u64) Allocator.Error!Outcome {
    if (size == 0 or size > max_size) return fail("size is from 1 to 4096");
    const d = &fr.debugger;
    const s = d.stopped orelse return fail(not_stopped);
    const e = if (d.engine) |*x| x else return fail(not_stopped);
    const at = try addressOf(fr, address) orelse return notAddress(arena, address);
    const got = try memory.slice(e.ctrl, arena, s.process, at, at +| size, false, 0);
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
    const e = if (d.engine) |*x| x else return fail(not_stopped);
    const at = if (address) |expr|
        try addressOf(fr, expr) orelse return notAddress(arena, expr)
    else if (d.stack.selectedRow()) |r| r.vaddr else s.vaddr;
    const mod = try place.moduleOf(e, arena, s.process, at);
    var access: rstd.artifact.Access = .init(e.ctrl.gpa);
    defer access.close(e.ctrl.io);
    const rdi = if (mod) |m| if (m.key.isZero()) null else try e.di.rdiFromKey(&access, m.key, false, 0) else null;
    var waits = false;
    if (mod) |m| if (rdi == null and !m.key.isZero() and e.di.loadState(m.key) == .loading) {
        waits = true;
    };
    const lo = leadStart(rdi, if (mod) |m| m.base else 0, at);
    const code = try memory.slice(e.ctrl, arena, s.process, lo, at +| count * max_inst, false, 0);
    waits = waits or code.stale;
    if (waits and !last) return .later;
    var files: sources.Files = .{ .io = fr.io, .arena = arena };
    var params: disasm_text.Params = .{
        .vaddr = lo,
        .style_flags = .{ .source_files_names = true, .source_lines = true, .symbol_names = true },
        .base_vaddr = if (mod) |m| m.base else 0,
        .rdi = rdi,
    };
    const bytes = readable(code);
    var lines = try instructions(arena, try disasm_text.fromCode(arena, params, bytes, files.sources()), lo, at, count);
    // the bytes before `at` are not instructions that lead to it: from `at` alone
    if (lines.len == 0 and at - lo < bytes.len) {
        params.vaddr = at;
        lines = try instructions(arena, try disasm_text.fromCode(arena, params, bytes[@intCast(at - lo)..], files.sources()), at, at, count);
    }
    if (lines.len == 0) return fail(try arena.print("No code can be read at 0x{x}.", .{at}));
    return debug_tools.json(arena, .{
        .address = try debug_tools.hex(arena, at),
        .module = if (mod) |m| m.name else null,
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

/// The bytes read from the first, up to the first that cannot be.
fn readable(code: memory.Slice) []const u8 {
    for (0..code.data.len) |i| {
        if (i / 64 < code.byte_bad_flags.len and code.byte_bad_flags[i / 64] & (@as(u64, 1) << @intCast(i % 64)) != 0) return code.data[0..i];
    }
    return code.data;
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
