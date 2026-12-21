//! A stack of one implicit draw parameter, with the value it has when
//! nothing is pushed.
//!
//! After the stacks `src/draw/draw.mdesk` generates (`DR_StackTable`,
//! `DR_StackPushImpl` and the rest in `src/draw/draw.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");

const Allocator = std.mem.Allocator;

pub fn Stack(comptime T: type) type {
    return struct {
        const Self = @This();

        /// What `top` gives when nothing is pushed (the reference's nil node).
        default: T,
        items: std.ArrayList(T) = .empty,

        pub fn init(default: T) Self {
            return .{ .default = default };
        }

        /// Pushes `v` and returns the value it hides.
        pub fn push(self: *Self, arena: Allocator, v: T) Allocator.Error!T {
            const old = self.top();
            try self.items.append(arena, v);
            return old;
        }

        /// Pops and returns the top value. Panics when nothing is pushed: a
        /// pop without its push is a bug in the caller.
        pub fn pop(self: *Self) T {
            return self.items.pop() orelse @panic("draw stack popped more than pushed");
        }

        pub fn top(self: Self) T {
            const n = self.items.items.len;
            return if (n == 0) self.default else self.items.items[n - 1];
        }
    };
}
