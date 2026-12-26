//! The fonts a user names in their file, as config text: `main_font` for
//! the interface and `code_font` for code, or `font` for both when
//! `use_alternative_font_for_ui` is 0. Each is a font file's path, or a
//! font's file name or family among the system's fonts (`rgl.font.cache`);
//! one empty, missing or unreadable leaves the default, which RIPTIDE
//! carries (#850; `build/carried_fonts.zig`). `fallback_fonts` names the
//! fonts for what those lack (`fallback_fonts.zig`).
//!
//! After the font settings of the user's schema (`src/raddbg/
//! raddbg.mdesk`) and "get fonts from config" in `rd_frame`
//! (`src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const carried = @import("carried_fonts");
const metadesk = @import("rstd").metadesk;
const settings_text = @import("settings_text.zig");
const fnt = @import("rstd").rgl.font.cache;

const Allocator = std.mem.Allocator;

pub const Settings = struct {
    gpa: Allocator,
    /// Null when the file does not say; the reference's default is 1.
    use_alternative_font_for_ui: ?bool = null,
    /// The strings are the settings'; empty when the file does not say.
    main_font: []const u8 = "",
    code_font: []const u8 = "",
    font: []const u8 = "",
    /// Separated by `;`, looked in before the ones RIPTIDE carries.
    fallback_fonts: []const u8 = "",

    pub fn deinit(self: *Settings) void {
        for ([_][]const u8{ self.main_font, self.code_font, self.font, self.fallback_fonts }) |s| self.gpa.free(s);
    }

    /// The fonts' paths, null for the default's.
    pub fn paths(self: *const Settings) struct { main: ?[]const u8, code: ?[]const u8 } {
        if (self.use_alternative_font_for_ui orelse true) return .{ .main = orNull(self.main_font), .code = orNull(self.code_font) };
        return .{ .main = orNull(self.font), .code = orNull(self.font) };
    }

    /// Sets the font `field` (one of the four) to `value`.
    pub fn set(self: *Settings, field: *[]const u8, value: []const u8) Allocator.Error!void {
        const owned = try self.gpa.dupe(u8, value);
        self.gpa.free(field.*);
        field.* = owned;
    }

    /// The fonts' tags in `cache`: each one named, or the carried one
    /// where none is named or it cannot be read, which `failed` names.
    pub fn open(self: *const Settings, arena: Allocator, cache: *fnt.Cache, io: std.Io) fnt.Face.Error!Opened {
        const p = self.paths();
        var failed: ?[]const u8 = null;
        const own_main = try userFont(cache, io, p.main, &failed);
        const own_code = try userFont(cache, io, p.code, &failed);
        return .{
            .main = own_main orelse try cache.tagFromData(carried.main),
            .code = own_code orelse try cache.tagFromData(carried.code),
            .faces = if (own_main) |tag| try faces(arena, cache, io, tag) else .{
                .strong = try cache.tagFromData(carried.main_strong),
                .emphasis = try cache.tagFromData(carried.main_emphasis),
                .strong_emphasis = try cache.tagFromData(carried.main_strong_emphasis),
            },
            .failed = failed,
        };
    }

    /// The settings as config text, which `read` reads back; only what
    /// the file said.
    pub fn write(self: *const Settings, gpa: Allocator) Allocator.Error![]u8 {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        var parts: std.ArrayList([]const u8) = .empty;
        if (self.use_alternative_font_for_ui) |b| try parts.append(arena, try settings_text.setting(arena, "use_alternative_font_for_ui", if (b) "1" else "0"));
        for ([_][]const u8{ "main_font", "code_font", "font", "fallback_fonts" }, [_][]const u8{ self.main_font, self.code_font, self.font, self.fallback_fonts }) |name, v| {
            if (v.len != 0) try parts.append(arena, try settings_text.setting(arena, name, v));
        }
        return std.mem.concat(gpa, u8, parts.items);
    }
};

/// The fonts opened, and the one named that could not be, if any.
pub const Opened = struct { main: fnt.Tag, code: fnt.Tag, faces: Faces, failed: ?[]const u8 };

/// The font at `path`; null for none, and for one that cannot be read,
/// which is then `failed`.
fn userFont(cache: *fnt.Cache, io: std.Io, path: ?[]const u8, failed: *?[]const u8) Allocator.Error!?fnt.Tag {
    return cache.tagFromPath(io, path orelse return null) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            failed.* = path;
            return null;
        },
    };
}

/// The other faces of the main font (#524), each null where it has none.
pub const Faces = struct { strong: ?fnt.Tag = null, emphasis: ?fnt.Tag = null, strong_emphasis: ?fnt.Tag = null };

/// The faces of the font `main`, by the names Windows' own fonts give
/// their files beside the regular one's (`b`, `bd`), or fonts named by
/// style (`-Bold`).
fn faces(arena: Allocator, cache: *fnt.Cache, io: std.Io, main: fnt.Tag) Allocator.Error!Faces {
    const path = cache.pathFromTag(main);
    return .{
        .strong = try face(arena, cache, io, path, &.{ "b", "bd", "-Bold" }),
        .emphasis = try face(arena, cache, io, path, &.{ "i", "-Italic" }),
        .strong_emphasis = try face(arena, cache, io, path, &.{ "z", "bi", "-BoldItalic" }),
    };
}

fn face(arena: Allocator, cache: *fnt.Cache, io: std.Io, main: []const u8, suffixes: []const []const u8) Allocator.Error!?fnt.Tag {
    for (suffixes) |x| {
        const path = try faceFile(arena, main, x) orelse continue;
        std.Io.Dir.cwd().access(io, path, .{}) catch continue;
        return cache.tagFromPath(io, path) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
    }
    return null;
}

/// The file a face with `suffix` would have beside `main`, the regular one.
pub fn faceFile(arena: Allocator, main: []const u8, suffix: []const u8) Allocator.Error!?[]const u8 {
    const ext = std.Io.Dir.path.extension(main);
    const stem = main[0 .. main.len - ext.len];
    if (stem.len == 0) return null;
    const named = std.ascii.endsWithIgnoreCase(stem, "-Regular");
    if (named != (suffix[0] == '-')) return null;
    return try std.mem.concat(arena, u8, &.{ stem[0 .. stem.len - if (named) "-Regular".len else 0], suffix, ext });
}

fn orNull(s: []const u8) ?[]const u8 {
    return if (s.len == 0) null else s;
}

/// The settings of `text`'s top-level nodes; the rest is passed over.
pub fn read(gpa: Allocator, text: []const u8) Allocator.Error!Settings {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const parsed = try metadesk.parseText(arena, "", text);
    var self: Settings = .{ .gpa = gpa };
    errdefer self.deinit();
    if (try settings_text.value(arena, parsed.root, "use_alternative_font_for_ui")) |v| self.use_alternative_font_for_ui = settings_text.flag(v);
    inline for (.{ "main_font", "code_font", "font", "fallback_fonts" }) |name| {
        if (try settings_text.value(arena, parsed.root, name)) |v| @field(self, name) = try gpa.dupe(u8, v);
    }
    return self;
}
