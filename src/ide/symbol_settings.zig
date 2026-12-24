//! The user's symbol settings in the user file (#387):
//! `auto_download_debug_info`, the RAD Debugger's user setting of that
//! name (`src/raddbg/raddbg.mdesk`, commit d33d0a49 of
//! EpicGames/raddebugger), on unless it is 0 or `false`, and `symbol_path`, the
//! servers and folders in order: `symbol_path: {
//! "https://msdl.microsoft.com/download/symbols", "C:/symbols" }`. Where
//! the file has none, `_NT_SYMBOL_PATH` gives it, as it gives the
//! reference's servers, and Microsoft's server alone without either.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const settings_text = @import("settings_text.zig");
const symbols = @import("../debug/__root__.zig").info.symbols;

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;

pub const Owned = struct {
    arena: std.heap.ArenaAllocator,
    value: symbols.Settings = .{},
    /// The file or the settings view gave `symbol_path`, which is written
    /// then; else it is the default's or `_NT_SYMBOL_PATH`'s.
    path_given: bool = false,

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
            self.value.download = settings_text.flag(v) orelse self.value.download;
        }
        if (parsed.root.childFromString("symbol_path")) |n| {
            var list: std.ArrayList([]const u8) = .empty;
            var it = n.first;
            while (it) |c| : (it = c.next) try list.append(a, try metadesk.escape.raw(a, c.string));
            self.value.path = list.items;
            self.path_given = true;
        }
        return self;
    }

    /// `_NT_SYMBOL_PATH`'s value, if it is set, for the path where the
    /// file gave none.
    pub fn fromEnvironment(self: *Owned, nt_symbol_path: ?[]const u8) Allocator.Error!void {
        if (self.path_given) return;
        const v = nt_symbol_path orelse return;
        if (std.mem.trim(u8, v, " \t").len == 0) return;
        self.value.path = try symbols.fromNtSymbolPath(self.arena.allocator(), v);
    }

    /// The path the settings view gave, its entries split at `;`.
    pub fn setPath(self: *Owned, text: []const u8) Allocator.Error!void {
        const a = self.arena.allocator();
        var list: std.ArrayList([]const u8) = .empty;
        var it = std.mem.splitScalar(u8, text, ';');
        while (it.next()) |p| {
            const t = std.mem.trim(u8, p, " \t");
            if (t.len != 0) try list.append(a, try a.dupe(u8, t));
        }
        self.value.path = list.items;
        self.path_given = true;
    }

    /// The path as the settings view shows it, its entries joined by `;`.
    pub fn pathText(self: *const Owned, arena: Allocator) Allocator.Error![]const u8 {
        return std.mem.join(arena, ";", self.value.path);
    }

    /// The settings as config text for the user file.
    pub fn write(self: *const Owned, gpa: Allocator) Allocator.Error![]u8 {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        const download = try settings_text.setting(arena, "auto_download_debug_info", if (self.value.download) "1" else "0");
        if (!self.path_given) return gpa.dupe(u8, download);
        const n = try Node.new(arena, null, "symbol_path");
        for (self.value.path) |p| _ = try Node.new(arena, n, p);
        return std.mem.concat(gpa, u8, &.{ download, try metadesk.text(arena, n) });
    }
};
