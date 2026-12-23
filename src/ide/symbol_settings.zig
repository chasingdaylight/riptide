//! The user's symbol settings in the user file (#387):
//! `auto_download_debug_info`, the RAD Debugger's user setting of that
//! name (`src/raddbg/raddbg.mdesk`, commit d33d0a49 of
//! EpicGames/raddebugger), on unless it is 0, and `symbol_path`, the
//! servers and folders in order, Microsoft's server alone when it is not
//! there: `symbol_path: { "https://msdl.microsoft.com/download/symbols",
//! "C:/symbols" }`.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const settings_text = @import("settings_text.zig");
const symbols = @import("../debug/__root__.zig").info.symbols;

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;

pub const Owned = struct {
    arena: std.heap.ArenaAllocator,
    value: symbols.Settings = .{},

    pub fn init(gpa: Allocator) Owned {
        return .{ .arena = .init(gpa) };
    }

    pub fn deinit(self: *Owned) void {
        self.arena.deinit();
    }

    /// The settings of the user file's text.
    pub fn read(gpa: Allocator, text: []const u8) Allocator.Error!Owned {
        var self: Owned = .init(gpa);
        errdefer self.deinit();
        const a = self.arena.allocator();
        const parsed = try metadesk.parseText(a, "", text);
        if (try settings_text.value(a, parsed.root, "auto_download_debug_info")) |v| {
            self.value.download = !std.mem.eql(u8, std.mem.trim(u8, v, " \t"), "0");
        }
        if (parsed.root.childFromString("symbol_path")) |n| {
            var list: std.ArrayList([]const u8) = .empty;
            var it = n.first;
            while (it) |c| : (it = c.next) try list.append(a, try metadesk.escape.raw(a, c.string));
            self.value.path = list.items;
        }
        return self;
    }

    /// The settings as config text for the user file.
    pub fn write(self: *const Owned, gpa: Allocator) Allocator.Error![]u8 {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const download = try settings_text.setting(arena, "auto_download_debug_info", if (self.value.download) "1" else "0");
        const n = try Node.new(arena, null, "symbol_path");
        for (self.value.path) |p| _ = try Node.new(arena, n, p);
        return std.mem.concat(gpa, u8, &.{ download, try metadesk.text(arena, n) });
    }
};
