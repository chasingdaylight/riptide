//! What the user's file has for the debugger as lists of entries that the
//! project's file can have too: type views (#863), and what Step Into goes
//! past (#867).

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const step_past = @import("step_past.zig");
const type_views = @import("type_views.zig");

const Allocator = std.mem.Allocator;

pub const Users = struct {
    arena: std.heap.ArenaAllocator,
    type_views: []const type_views.TypeView = &.{},
    steps_past: []const step_past.StepPast = &.{},

    pub fn init(gpa: Allocator) Users {
        return .{ .arena = .init(gpa) };
    }

    pub fn deinit(self: *Users) void {
        self.arena.deinit();
    }

    /// The entries of the user's file's `text`, in place of those before.
    pub fn readAll(self: *Users, text: []const u8) Allocator.Error!void {
        var fresh: Users = .init(self.arena.child_allocator);
        errdefer fresh.deinit();
        const a = fresh.arena.allocator();
        const parsed = try metadesk.parseText(a, "", text);
        var views: std.ArrayList(type_views.TypeView) = .empty;
        var steps: std.ArrayList(step_past.StepPast) = .empty;
        var it = parsed.root.first;
        while (it) |n| : (it = n.next) {
            if (std.mem.eql(u8, n.string, type_views.setting)) try views.append(a, try type_views.read(a, n));
            if (std.mem.eql(u8, n.string, step_past.setting)) try steps.append(a, try step_past.read(a, n));
        }
        fresh.type_views = views.items;
        fresh.steps_past = steps.items;
        self.deinit();
        self.* = fresh;
    }

    /// The entries as config text, in `gpa`; empty for none.
    pub fn writeAll(self: *const Users, gpa: Allocator) Allocator.Error![]u8 {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var parts: std.ArrayList([]const u8) = .empty;
        for (self.type_views) |v| try parts.append(arena, try type_views.write(arena, v));
        for (self.steps_past) |s| try parts.append(arena, try step_past.write(arena, s));
        return std.mem.concat(gpa, u8, parts.items);
    }
};
