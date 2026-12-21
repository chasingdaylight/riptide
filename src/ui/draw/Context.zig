//! Which bucket the next draw calls go to: a stack of buckets, the top one
//! selected. Its memory is the frame arena's, as the buckets' are.
//!
//! After `DR_ThreadCtx`, `dr_begin_frame`, `dr_push_bucket`, `dr_pop_bucket`
//! and `dr_top_bucket` (`src/draw/draw.h`, `draw.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const Bucket = @import("Bucket.zig");

const Allocator = std.mem.Allocator;

const Context = @This();

selection: std.ArrayList(*Bucket) = .empty,

pub const empty: Context = .{};

/// Forgets the selection, whose memory went with the last frame's arena
/// (`dr_begin_frame`, which also resets that arena; here its owner does).
pub fn beginFrame(self: *Context) void {
    self.selection = .empty;
}

pub fn pushBucket(self: *Context, arena: Allocator, bucket: *Bucket) Allocator.Error!void {
    try self.selection.append(arena, bucket);
}

/// Panics when no bucket is pushed: a pop without its push is a bug in the
/// caller.
pub fn popBucket(self: *Context) void {
    _ = self.selection.pop() orelse @panic("draw bucket popped more than pushed");
}

/// The selected bucket, or null when none is.
pub fn topBucket(self: *const Context) ?*Bucket {
    const n = self.selection.items.len;
    return if (n == 0) null else self.selection.items[n - 1];
}
