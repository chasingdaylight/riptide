//! The debuggee's memory as a debug adapter reads it (`readMemory`): pages
//! of 4 KiB, each asked for when a view reads it and kept until the next
//! stop or write, with the bytes read before it, so that those that changed
//! are known; the bytes the adapter could not read are said so. What is
//! written (`writeMemory`) waits here until the session asks for it.

const std = @import("std");
const engine_memory = @import("../engine/memory.zig");

const Allocator = std.mem.Allocator;

const Memory = @This();

pub const page_size = engine_memory.page_size;

/// The most pages kept: past it, those of older stops go.
const max_pages = 1024;

const Page = struct {
    /// From the page's first byte, as far as it could be read.
    data: []u8 = &.{},
    prev: []u8 = &.{},
    /// The generation `data` is of; 0 for never read.
    gen: u32 = 0,
    pending: bool = false,
};

/// A page asked for, and when.
pub const Ref = struct { page: u64, gen: u32 };

pub const Write = struct { vaddr: u64, data: []const u8 };

/// What a read found of its range.
pub const Got = struct {
    /// A page is not read yet, or is of an older generation.
    stale: bool = false,
    any_bad: bool = false,
    any_changed: bool = false,
};

gpa: Allocator,
/// Counts the stops and the writes.
gen: u32 = 1,
/// Counts what makes a read give other bytes.
version: u64 = 0,
pages: std.AutoHashMapUnmanaged(u64, Page) = .empty,
/// The pages the views read, not yet asked of the adapter.
wanted: std.ArrayList(Ref) = .empty,
/// What is to be written, in `gpa`.
writes: std.ArrayList(Write) = .empty,
can_read: bool = false,
can_write: bool = false,

pub fn init(gpa: Allocator) Memory {
    return .{ .gpa = gpa };
}

pub fn deinit(self: *Memory) void {
    self.clear();
    self.pages.deinit(self.gpa);
    self.wanted.deinit(self.gpa);
    for (self.writes.items) |w| self.gpa.free(w.data);
    self.writes.deinit(self.gpa);
}

fn clear(self: *Memory) void {
    var it = self.pages.valueIterator();
    while (it.next()) |p| {
        self.gpa.free(p.data);
        self.gpa.free(p.prev);
    }
    self.pages.clearRetainingCapacity();
}

/// The memory may have changed: each page is read again when next asked for.
pub fn invalidate(self: *Memory) void {
    self.gen +%= 1;
    self.version += 1;
    if (self.gen == 0) self.gen = 1;
    // not while an answer is awaited, which finds its page
    if (self.pages.count() <= max_pages) return;
    var it = self.pages.valueIterator();
    while (it.next()) |p| if (p.pending) return;
    self.clear();
}

fn setBit(flags: []u64, i: usize) void {
    flags[i / 64] |= @as(u64, 1) << @intCast(i % 64);
}

/// The bytes from `vaddr` into `out`, without waiting: those not had are
/// zero and in `bad`, those that changed since the read before in
/// `changed`, a bit each; pages not had, or of an older generation, are
/// asked for.
pub fn read(self: *Memory, vaddr: u64, out: []u8, bad: ?[]u64, changed: ?[]u64) Allocator.Error!Got {
    var got: Got = .{};
    var i: usize = 0;
    while (i < out.len) {
        const at = vaddr +% i;
        const page = at / page_size;
        const off: usize = @intCast(at % page_size);
        const n = @min(out.len - i, page_size - off);
        const gop = try self.pages.getOrPut(self.gpa, page);
        if (!gop.found_existing) gop.value_ptr.* = .{};
        const p = gop.value_ptr;
        if (p.gen != self.gen) {
            got.stale = true;
            if (!p.pending and self.can_read) {
                try self.wanted.append(self.gpa, .{ .page = page, .gen = self.gen });
                p.pending = true;
            }
        }
        for (off..off + n, i..) |o, k| {
            if (o >= p.data.len) {
                out[k] = 0;
                got.any_bad = true;
                if (bad) |b| setBit(b, k);
                continue;
            }
            out[k] = p.data[o];
            if (o < p.prev.len and p.prev[o] != p.data[o]) {
                got.any_changed = true;
                if (changed) |c| setBit(c, k);
            }
        }
        i += n;
    }
    return got;
}

/// The bytes of a page asked for; empty where it could not be read.
pub fn answered(self: *Memory, r: Ref, data: []const u8) Allocator.Error!void {
    const p = self.pages.getPtr(r.page) orelse return;
    const copy = try self.gpa.dupe(u8, data[0..@min(data.len, page_size)]);
    self.gpa.free(p.prev);
    p.prev = p.data;
    p.data = copy;
    p.gen = r.gen;
    self.version += 1;
    p.pending = false;
}

/// `data` to be written at `vaddr`; false where the adapter does not.
pub fn write(self: *Memory, vaddr: u64, data: []const u8) Allocator.Error!bool {
    if (!self.can_write or data.len == 0) return false;
    const copy = try self.gpa.dupe(u8, data);
    errdefer self.gpa.free(copy);
    try self.writes.append(self.gpa, .{ .vaddr = vaddr, .data = copy });
    return true;
}

/// Whether the session has something to ask the adapter for.
pub fn waiting(self: *const Memory) bool {
    return self.wanted.items.len != 0 or self.writes.items.len != 0;
}

test {
    _ = @import("_test/Memory.zig");
}
