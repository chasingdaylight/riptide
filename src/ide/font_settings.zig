//! The fonts a user names in their file, as config text: `main_font` for
//! the interface and `code_font` for code, or `font` for both when
//! `use_alternative_font_for_ui` is 0. Each is a font file's path; one
//! empty, missing or unreadable leaves the default.
//!
//! After the font settings of the user's schema (`src/raddbg/
//! raddbg.mdesk`) and "get fonts from config" in `rd_frame`
//! (`src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools. Unlike the reference, a name is
//! not looked for among the system's fonts.

const std = @import("std");
const metadesk = @import("rstd").metadesk;

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;

pub const Settings = struct {
    gpa: Allocator,
    /// Null when the file does not say; the reference's default is 1.
    use_alternative_font_for_ui: ?bool = null,
    /// The strings are the settings'; empty when the file does not say.
    main_font: []const u8 = "",
    code_font: []const u8 = "",
    font: []const u8 = "",

    pub fn deinit(self: *Settings) void {
        for ([_][]const u8{ self.main_font, self.code_font, self.font }) |s| self.gpa.free(s);
    }

    /// The fonts' paths, null for the default's.
    pub fn paths(self: *const Settings) struct { main: ?[]const u8, code: ?[]const u8 } {
        if (self.use_alternative_font_for_ui orelse true) return .{ .main = orNull(self.main_font), .code = orNull(self.code_font) };
        return .{ .main = orNull(self.font), .code = orNull(self.font) };
    }

    /// The settings as config text, which `read` reads back; only what
    /// the file said.
    pub fn write(self: *const Settings, gpa: Allocator) Allocator.Error![]u8 {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var parts: std.ArrayList([]const u8) = .empty;
        if (self.use_alternative_font_for_ui) |b| try parts.append(arena, try setting(arena, "use_alternative_font_for_ui", if (b) "1" else "0"));
        for ([_][]const u8{ "main_font", "code_font", "font" }, [_][]const u8{ self.main_font, self.code_font, self.font }) |name, v| {
            if (v.len != 0) try parts.append(arena, try setting(arena, name, v));
        }
        return std.mem.concat(gpa, u8, parts.items);
    }
};

fn orNull(s: []const u8) ?[]const u8 {
    return if (s.len == 0) null else s;
}

fn setting(arena: Allocator, name: []const u8, string: []const u8) Allocator.Error![]u8 {
    const n = try Node.new(arena, null, name);
    _ = try Node.new(arena, n, string);
    return metadesk.text(arena, n);
}

/// The settings of `text`'s top-level nodes; the rest is passed over.
pub fn read(gpa: Allocator, text: []const u8) Allocator.Error!Settings {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try metadesk.parseText(arena, "", text);
    var self: Settings = .{ .gpa = gpa };
    errdefer self.deinit();
    if (try value(arena, parsed.root, "use_alternative_font_for_ui")) |v| self.use_alternative_font_for_ui = !(std.mem.eql(u8, v, "0") or std.mem.eql(u8, v, "false"));
    inline for (.{ "main_font", "code_font", "font" }) |name| {
        if (try value(arena, parsed.root, name)) |v| @field(self, name) = try gpa.dupe(u8, v);
    }
    return self;
}

fn value(arena: Allocator, root: *const Node, name: []const u8) Allocator.Error!?[]const u8 {
    const n = root.childFromString(name) orelse return null;
    const v = n.first orelse return null;
    return try metadesk.escape.raw(arena, v.string);
}
