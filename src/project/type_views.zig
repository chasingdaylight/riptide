//! Type views (#863): what the values of a type show in the debugger's
//! views, as an expression of the value's members, `type_view` in the
//! user's file and the project's. After the reference's (`type_view` in
//! `src/raddbg/raddbg.mdesk`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const lenses = @import("../debug/eval/lenses.zig");
const settings_text = @import("../ide/settings_text.zig");

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;

pub const TypeView = lenses.TypeView;

/// A view's name in the user's file and the project's.
pub const setting = "type_view";

/// The project's setting for the views of MSVC's C++ library.
pub const stl_setting = "use_default_stl_type_views";

/// The view the config text's node `n` has, in `a`.
pub fn read(a: Allocator, n: *const Node) Allocator.Error!TypeView {
    return .{ .pattern = try settings_text.value(a, n, "type") orelse "", .expr = try settings_text.value(a, n, "expr") orelse "" };
}

/// `v` as config text.
pub fn write(arena: Allocator, v: TypeView) Allocator.Error![]const u8 {
    const n = try Node.new(arena, null, setting);
    if (v.pattern.len != 0) _ = try Node.new(arena, try Node.new(arena, n, "type"), v.pattern);
    if (v.expr.len != 0) _ = try Node.new(arena, try Node.new(arena, n, "expr"), v.expr);
    return metadesk.text(arena, n);
}

/// The user's own.
pub const Users = struct {
    arena: std.heap.ArenaAllocator,
    list: []const TypeView = &.{},

    pub fn init(gpa: Allocator) Users {
        return .{ .arena = .init(gpa) };
    }

    pub fn deinit(self: *Users) void {
        self.arena.deinit();
    }

    /// The views of the user's file's `text`, in place of those before.
    pub fn readAll(self: *Users, text: []const u8) Allocator.Error!void {
        var fresh: Users = .init(self.arena.child_allocator);
        errdefer fresh.deinit();
        const a = fresh.arena.allocator();
        const parsed = try metadesk.parseText(a, "", text);
        var list: std.ArrayList(TypeView) = .empty;
        var it = parsed.root.first;
        while (it) |n| : (it = n.next) if (std.mem.eql(u8, n.string, setting)) try list.append(a, try read(a, n));
        fresh.list = list.items;
        self.deinit();
        self.* = fresh;
    }

    /// The views as config text, in `gpa`; empty for none.
    pub fn writeAll(self: *const Users, gpa: Allocator) Allocator.Error![]u8 {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var parts: std.ArrayList([]const u8) = .empty;
        for (self.list) |v| try parts.append(arena, try write(arena, v));
        return std.mem.concat(gpa, u8, parts.items);
    }
};

test {
    _ = @import("_test/type_views.zig");
}
