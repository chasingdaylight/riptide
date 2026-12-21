//! Instances kept in batches of a fixed capacity, so that an instance stays
//! where it is while more are pushed.
//!
//! After `R_Batch`, `R_BatchList`, `r_batch_list_make` and
//! `r_batch_list_push_inst` (`src/render/render_core.h`, `render_core.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools.

const std = @import("std");

const Allocator = std.mem.Allocator;

/// The reference's capacity of a new batch, in instances.
pub const default_cap = 256;

pub fn BatchList(comptime T: type) type {
    return struct {
        const Self = @This();

        pub const Batch = struct {
            /// The batch's room; the first `len` are its instances.
            buf: []T,
            len: usize = 0,

            pub fn items(self: Batch) []T {
                return self.buf[0..self.len];
            }
        };

        batches: std.ArrayList(Batch) = .empty,
        /// The instances in all batches.
        count: usize = 0,

        pub const empty: Self = .{};

        /// Room for one more instance, at the end of the last batch or in a
        /// new one of `batch_cap` instances; the caller fills it in.
        pub fn push(self: *Self, arena: Allocator, batch_cap: usize) Allocator.Error!*T {
            const n = self.batches.items.len;
            if (n == 0 or self.batches.items[n - 1].len == self.batches.items[n - 1].buf.len) {
                try self.batches.ensureUnusedCapacity(arena, 1);
                const buf = try arena.alloc(T, @max(batch_cap, 1));
                self.batches.appendAssumeCapacity(.{ .buf = buf });
            }
            const last = &self.batches.items[self.batches.items.len - 1];
            last.len += 1;
            self.count += 1;
            return &last.buf[last.len - 1];
        }

        /// A list of the same instances whose pushes cannot write into this
        /// one's batches: each batch's room ends at its last instance.
        pub fn share(self: Self, arena: Allocator) Allocator.Error!Self {
            const copy = try arena.dupe(Batch, self.batches.items);
            for (copy) |*b| b.buf = b.buf[0..b.len];
            return .{ .batches = .fromOwnedSlice(copy), .count = self.count };
        }
    };
}
