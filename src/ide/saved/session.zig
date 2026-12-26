//! The session's file as data (#772): which it is, and the lock on it,
//! which goes over as it is (`running.zig`), so that no other window takes
//! it in between. No write runs at a reload (`settled.zig`), and the next
//! interface writes it anew.

const std = @import("std");
const running = @import("running.zig");
const Session = @import("../session/Session.zig");

const Allocator = std.mem.Allocator;

pub const Saved = struct {
    /// Whether the window has one.
    held: bool = false,
    root: []const u8 = "",
    path: []const u8 = "",
    blocked: bool = false,
    failed: bool = false,

    pub fn take(giver: *running.Giver, s: *const Session) Allocator.Error!Saved {
        const store = if (s.store) |*x| x else return .{};
        giver.session_lock = store.lock;
        return .{ .held = true, .root = store.root, .path = store.path, .blocked = store.blocked, .failed = s.failed };
    }

    pub fn put(self: *const Saved, taker: *running.Taker, s: *Session) running.Error!void {
        if (!self.held) return;
        const root = try s.gpa.dupe(u8, self.root);
        errdefer s.gpa.free(root);
        const path = try s.gpa.dupe(u8, self.path);
        errdefer s.gpa.free(path);
        s.store = .{ .gpa = s.gpa, .root = root, .path = path, .lock = try taker.sessionLock(), .blocked = self.blocked };
        s.failed = self.failed;
    }
};
