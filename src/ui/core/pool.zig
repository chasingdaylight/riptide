//! Nodes by key, those not used in the last two builds dropped to a free
//! list for new keys to reuse: the animated values and the theme colors
//! (the reference's least recently used lists of `UI_AnimNode` and
//! `UI_ThemePatternCacheNode`, `src/ui/ui_core.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");

const Allocator = std.mem.Allocator;

/// `last_used` names `Node`'s field holding the last build it was used in.
pub fn Pool(comptime Node: type, comptime last_used: []const u8) type {
    return struct {
        const Self = @This();

        nodes: std.AutoHashMapUnmanaged(u64, *Node) = .empty,
        free: std.ArrayList(*Node) = .empty,

        pub fn deinit(self: *Self, gpa: Allocator) void {
            self.nodes.deinit(gpa);
            self.free.deinit(gpa);
        }

        /// Drops the nodes not used in the last two builds.
        pub fn prune(self: *Self, gpa: Allocator, scratch: Allocator, build_index: u64) Allocator.Error!void {
            var stale: std.ArrayList(u64) = .empty;
            var it = self.nodes.iterator();
            while (it.next()) |e| {
                if (@field(e.value_ptr.*, last_used) + 2 < build_index) try stale.append(scratch, e.key_ptr.*);
            }
            try self.free.ensureUnusedCapacity(gpa, stale.items.len);
            for (stale.items) |k| {
                const kv = self.nodes.fetchRemove(k) orelse continue;
                self.free.appendAssumeCapacity(kv.value);
            }
        }
    };
}
