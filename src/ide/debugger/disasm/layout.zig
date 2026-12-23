//! The Disassembly view's range and its lines' addresses and marks: the
//! code from the page of an address, the line of an address and the
//! address of a line, and the debugger's marks on the lines of the
//! threads, the address breakpoints and the run's end. After
//! `RD_VIEW_UI_FUNCTION_DEF(disasm)` (its range snapped down to a page)
//! and the disassembly's parts of `rd_code_view_build`
//! (`src/raddbg/raddbg_views.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.
// cspell:ignore vaddr

const std = @import("std");
const rstd = @import("rstd");
const debug = @import("../../../debug/__root__.zig");
const ui = @import("../../../ui/__root__.zig");

const Allocator = std.mem.Allocator;
const Info = debug.disasm.text.Info;
const Mark = ui.editor.debug_margins.Mark;

pub const Range = rstd.bytes.Range;

/// The bytes a view shows from its address: `e_range_from_eval`'s 16 KB.
pub const default_size = 16 * 1024;

/// `size` bytes from the page of `vaddr` (`& ~(0x1000 - 1)`).
pub fn around(vaddr: u64, size: u64) Range {
    const min = vaddr & ~@as(u64, 0xfff);
    return .{ .min = min, .max = min +| size };
}

/// The line of the instruction at `vaddr`; null outside `range`.
pub fn lineOf(info: *const Info, range: Range, vaddr: u64) ?u64 {
    if (!range.contains(vaddr) or info.lines.len == 0) return null;
    return info.idxFromCodeOff(vaddr - range.min);
}

/// The address of line `idx`: its instruction's, or the next one's for a
/// source line.
pub fn vaddrOf(info: *const Info, range: Range, idx: u64) u64 {
    return range.min + info.codeOffFromIdx(@intCast(idx));
}

pub const Thread = struct {
    vaddr: u64,
    /// Its mark's ID: the thread's handle (`margins.threadId`).
    id: u64,
    selected: bool = false,
    bad: bool = false,
    unwound: bool = false,
};

pub const Breakpoint = struct {
    vaddr: u64,
    /// Its number from 1 in the project's breakpoints.
    id: u64,
    disabled: bool = false,
};

pub const Marks = struct {
    threads: []const Thread = &.{},
    breakpoints: []const Breakpoint = &.{},
    /// The address a run goes to, 0 for none.
    run_to: u64 = 0,
};

/// The margins' marks of the lines in `range` that `m` has addresses on.
pub fn marks(arena: Allocator, info: *const Info, range: Range, m: Marks) Allocator.Error![]const Mark {
    var out: std.ArrayList(Mark) = .empty;
    for (m.breakpoints) |b| if (lineOf(info, range, b.vaddr)) |line| {
        try out.append(arena, .{ .line = line, .kind = .breakpoint, .disabled = b.disabled, .id = b.id });
    };
    for (m.threads) |t| if (lineOf(info, range, t.vaddr)) |line| {
        try out.append(arena, .{ .line = line, .kind = .thread, .selected = t.selected, .bad = t.bad, .unwound = t.unwound, .id = t.id });
    };
    if (m.run_to != 0) if (lineOf(info, range, m.run_to)) |line| {
        try out.append(arena, .{ .line = line, .kind = .run_to });
    };
    return out.items;
}
