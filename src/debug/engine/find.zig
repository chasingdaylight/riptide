//! Bytes looked for in a program's memory (#872), as gdb's `find` and
//! lldb's `memory find` do: the ranges that can be read, a chunk at a time,
//! from an address on or back from it, then from the other end. Not the
//! reference's, which has no such search.

const std = @import("std");
const demon = @import("rstd").demon;

const Allocator = std.mem.Allocator;
pub const Range = demon.Range;

/// The starts of a match looked at with one read.
const chunk_size = 1 << 20;
const page_size = 4096;

/// The memory searched.
pub const Memory = struct {
    ctx: *anyopaque,
    /// The first range at or past an address that can be read, or its part
    /// from there on; null past the last.
    next: *const fn (ctx: *anyopaque, vaddr: u64) ?Range,
    /// The count read from an address on.
    read: *const fn (ctx: *anyopaque, vaddr: u64, dst: []u8) u64,
};

/// Shared with the thread that searches.
pub const Progress = struct {
    /// Where the search is.
    at: std.atomic.Value(u64) = .init(0),
    cancel: std.atomic.Value(bool) = .init(false),
};

pub const Params = struct {
    needle: []const u8,
    /// A match lies within it.
    within: Range,
    /// Forward the first start looked at, backward the first not looked at.
    from: u64,
    backward: bool = false,
};

pub const Found = struct {
    vaddr: u64,
    /// Beyond `from`, from the other end of the memory.
    wrapped: bool,
};

/// The next match, or null where there is none or the search was canceled.
pub fn find(gpa: Allocator, m: Memory, p: Params, progress: *Progress) Allocator.Error!?Found {
    if (p.needle.len == 0 or p.within.len() < p.needle.len) return null;
    var ranges: std.ArrayList(Range) = .empty;
    defer ranges.deinit(gpa);
    try gather(gpa, &ranges, m, p.within, progress);
    const buf = try gpa.alloc(u8, chunk_size + p.needle.len - 1);
    defer gpa.free(buf);
    const end = p.within.max - p.needle.len + 1;
    const from = std.math.clamp(p.from, p.within.min, end);
    const above: Range = .{ .min = from, .max = end };
    const below: Range = .{ .min = p.within.min, .max = from };
    const order: [2]Range = if (p.backward) .{ below, above } else .{ above, below };
    for (order, 0..) |starts, i| {
        if (scan(m, ranges.items, p, starts, buf, progress)) |v| return .{ .vaddr = v, .wrapped = i == 1 };
    }
    return null;
}

/// The ranges of `within` that can be read, those that touch made one.
fn gather(gpa: Allocator, out: *std.ArrayList(Range), m: Memory, within: Range, progress: *Progress) Allocator.Error!void {
    var at = within.min;
    while (at < within.max and !progress.cancel.load(.monotonic)) {
        const r = m.next(m.ctx, at) orelse break;
        if (r.min >= within.max or r.max <= at) break;
        const max = @min(r.max, within.max);
        if (out.items.len != 0 and out.items[out.items.len - 1].max == r.min) {
            out.items[out.items.len - 1].max = max;
        } else try out.append(gpa, .{ .min = r.min, .max = max });
        at = max;
    }
}

/// The first match, or the last going backward, that starts in `starts`.
fn scan(m: Memory, ranges: []const Range, p: Params, starts: Range, buf: []u8, progress: *Progress) ?u64 {
    for (0..ranges.len) |i| {
        const r = ranges[if (p.backward) ranges.len - 1 - i else i];
        if (r.len() < p.needle.len) continue;
        const lo = @max(r.min, starts.min);
        const hi = @min(r.max - p.needle.len + 1, starts.max);
        if (lo >= hi) continue;
        var left: Range = .{ .min = lo, .max = hi };
        while (left.len() != 0) {
            if (progress.cancel.load(.monotonic)) return null;
            const n = @min(left.len(), chunk_size);
            const at = if (p.backward) left.max - n else left.min;
            progress.at.store(at, .monotonic);
            if (inWindow(m, at, buf[0..@intCast(n + p.needle.len - 1)], p)) |k| return at + k;
            if (p.backward) left.max = at else left.min = at + n;
        }
    }
    return null;
}

/// The match in the memory from `at` on that fills `buf`; where not all of
/// it can be read, in what can, page by page.
fn inWindow(m: Memory, at: u64, buf: []u8, p: Params) ?usize {
    var run: usize = 0;
    var i: usize = @intCast(@min(buf.len, m.read(m.ctx, at, buf)));
    var last: ?usize = null;
    while (true) {
        const page_end: usize = @intCast(@min(buf.len, std.mem.alignForward(u64, at + i + 1, page_size) - at));
        const got: usize = if (i == buf.len) 0 else @intCast(@min(page_end - i, m.read(m.ctx, at + i, buf[i..page_end])));
        i += got;
        if (i == page_end and i != buf.len) continue;
        const part = buf[run..i];
        if (if (p.backward) std.mem.findLast(u8, part, p.needle) else std.mem.find(u8, part, p.needle)) |k| {
            if (!p.backward) return run + k;
            last = run + k;
        }
        if (page_end == buf.len) return last;
        run = page_end;
        i = page_end;
    }
}
