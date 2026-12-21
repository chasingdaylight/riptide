//! The font cache: the fonts opened by path or from memory, each font's
//! glyphs per size and raster flags, placed in shared atlas textures, and
//! the runs of text made this frame. No state outside the value.
//!
//! After `FNT_State`, the font tags, `fnt_hash2style_from_tag_size_flags`,
//! `fnt_metrics_from_tag_size`, `fnt_init`, `fnt_reset` and `fnt_frame`
//! (`src/font_cache/font_cache.h`, `font_cache.c`), commit d33d0a49 of
//! EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const types = @import("types.zig");
const raster = @import("raster.zig");
const run = @import("run.zig");
const measure = @import("measure.zig");
const Atlas = @import("Atlas.zig");
const Face = @import("Face.zig");
const Style = @import("Style.zig");

const Allocator = std.mem.Allocator;
const Tag = types.Tag;

const Cache = @This();

gpa: Allocator,
/// The runs and their pieces, dropped by `frame`.
frame_arena: std.heap.ArenaAllocator,
frame_index: u64 = 1,
/// Indexed by tag; never moved or dropped before `deinit`.
faces: std.ArrayList(*Face) = .empty,
/// Keys are the faces' paths.
paths: std.StringHashMapUnmanaged(Tag) = .empty,
datas: std.AutoHashMapUnmanaged(DataKey, Tag) = .empty,
styles: std.AutoHashMapUnmanaged(Style.Key, *Style) = .empty,
atlases: std.ArrayList(*Atlas) = .empty,
/// A glyph's coverage between rasterizing and placing it.
scratch: std.ArrayList(u8) = .empty,

const DataKey = struct { ptr: usize, len: usize };

/// The largest font file read.
pub const max_font_bytes = 64 << 20;

pub const OpenError = Face.Error || error{ FontNotFound, FontUnreadable };
pub const Error = raster.Error;

/// `fnt_init`
pub fn init(gpa: Allocator) Cache {
    return .{ .gpa = gpa, .frame_arena = .init(gpa) };
}

pub fn deinit(self: *Cache) void {
    self.reset();
    self.styles.deinit(self.gpa);
    self.atlases.deinit(self.gpa);
    for (self.faces.items) |face| face.destroy(self.gpa);
    self.faces.deinit(self.gpa);
    self.paths.deinit(self.gpa);
    self.datas.deinit(self.gpa);
    self.scratch.deinit(self.gpa);
    self.frame_arena.deinit();
    self.* = undefined;
}

/// Drops this frame's runs; runs made before are invalid after (`fnt_frame`).
pub fn frame(self: *Cache) void {
    self.frame_index += 1;
    _ = self.frame_arena.reset(.retain_capacity);
}

/// Drops every glyph, atlas and run, keeping the fonts and their tags
/// (`fnt_reset`). Runs made before are invalid after.
pub fn reset(self: *Cache) void {
    var it = self.styles.valueIterator();
    while (it.next()) |style| style.*.destroy(self.gpa);
    self.styles.clearRetainingCapacity();
    for (self.atlases.items) |atlas| atlas.destroy(self.gpa);
    self.atlases.clearRetainingCapacity();
}

/// The font at `path`, opened once (`fnt_tag_from_path`). Unlike the
/// reference, a font that cannot be read or parsed is an error, and the
/// system's fonts folders are not searched.
pub fn tagFromPath(self: *Cache, io: std.Io, path: []const u8) OpenError!Tag {
    if (self.paths.get(path)) |tag| return tag;
    const data = std.Io.Dir.cwd().readFileAlloc(io, path, self.gpa, .limited(max_font_bytes)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.FileNotFound => return error.FontNotFound,
        else => return error.FontUnreadable,
    };
    const face = face: {
        errdefer self.gpa.free(data);
        break :face try Face.create(self.gpa, data, true, path);
    };
    errdefer face.destroy(self.gpa);
    try self.paths.ensureUnusedCapacity(self.gpa, 1);
    const tag = try self.addFace(face);
    self.paths.putAssumeCapacityNoClobber(face.path, tag);
    return tag;
}

/// The font in `data`, which must outlive the cache, opened once per slice
/// (`fnt_tag_from_static_data_string`).
pub fn tagFromData(self: *Cache, data: []const u8) Face.Error!Tag {
    const key: DataKey = .{ .ptr = @intFromPtr(data.ptr), .len = data.len };
    if (self.datas.get(key)) |tag| return tag;
    const face = try Face.create(self.gpa, data, false, "");
    errdefer face.destroy(self.gpa);
    try self.datas.ensureUnusedCapacity(self.gpa, 1);
    const tag = try self.addFace(face);
    self.datas.putAssumeCapacityNoClobber(key, tag);
    return tag;
}

/// The path a font was opened from; empty for one from memory
/// (`fnt_path_from_tag`).
pub fn pathFromTag(self: *const Cache, tag: Tag) []const u8 {
    return self.faceOf(tag).path;
}

/// The metrics at `size` points (`fnt_metrics_from_tag_size`).
pub fn metrics(self: *const Cache, tag: Tag, size: f32) types.Metrics {
    return self.faceOf(tag).metrics(size);
}

pub const runFromString = run.fromString;
pub const dimFromString = measure.dimFromString;
pub const dimFromStrings = measure.dimFromStrings;
pub const columnSize = measure.columnSize;
pub const charPosFromX = measure.charPosFromX;
pub const wrappedLines = measure.wrappedLines;

/// Panics on a tag this cache did not make: a caller's broken invariant.
pub fn faceOf(self: *const Cache, tag: Tag) *Face {
    const i = @backingInt(tag);
    if (i >= self.faces.items.len) @panic("font tag from another cache");
    return self.faces.items[i];
}

/// The style of `tag` at `size` with `flags`, made on first use
/// (`fnt_hash2style_from_tag_size_flags`).
pub fn styleOf(self: *Cache, tag: Tag, size: f32, flags: types.RasterFlags) Allocator.Error!*Style {
    const key: Style.Key = .{ .tag = tag, .size_bits = @bitCast(size), .flags = flags };
    const entry = try self.styles.getOrPut(self.gpa, key);
    if (entry.found_existing) return entry.value_ptr.*;
    errdefer self.styles.removeByPtr(entry.key_ptr);
    entry.value_ptr.* = try Style.create(self.gpa, types.emPixels(size), self.metrics(tag, size), flags);
    return entry.value_ptr.*;
}

/// `codepoint`'s glyph in `style`, rasterized and placed on first use;
/// null is bytes that are not UTF-8.
pub fn glyphOf(self: *Cache, style: *Style, face: *Face, codepoint: ?u21) Error!Style.Glyph {
    const key: u32 = codepoint orelse Style.invalid_key;
    if (style.glyphs.get(key)) |g| return g;
    try style.glyphs.ensureUnusedCapacity(self.gpa, 1);
    var g: Style.Glyph = .{};
    // the reference rasterizes nothing at a size of 0 or less
    if (style.em_px > 0) {
        const bmp = try raster.glyph(self.gpa, face, codepoint, style.em_px, style.flags, &self.scratch);
        g.advance = bmp.advance;
        if (bmp.width > 0 and bmp.height > 0) {
            g.height = style.lineRasterHeight();
            g.offset = .{ .x = @floatFromInt(bmp.off_x), .y = @floatFromInt(bmp.off_y) };
            if (try self.place(bmp.width, bmp.height)) |at| {
                at.atlas.fill(at.x, at.y, bmp.width, self.scratch.items);
                const x: f32 = @floatFromInt(at.x);
                const y: f32 = @floatFromInt(at.y);
                g.texture = &at.atlas.image;
                g.subrect = .{
                    .min = .{ .x = x, .y = y },
                    .max = .{ .x = x + @as(f32, @floatFromInt(bmp.width)), .y = y + @as(f32, @floatFromInt(bmp.height)) },
                };
            }
        }
    }
    style.glyphs.putAssumeCapacityNoClobber(key, g);
    return g;
}

fn addFace(self: *Cache, face: *Face) Allocator.Error!Tag {
    const tag: Tag = @fromBackingInt(@intCast(self.faces.items.len));
    try self.faces.append(self.gpa, face);
    return tag;
}

const Placement = struct { atlas: *Atlas, x: u32, y: u32 };

/// Room for a `w` by `h` bitmap in the first atlas that has it, in a new
/// one if none has, or null past the reference's 64 atlases.
fn place(self: *Cache, w: u32, h: u32) Allocator.Error!?Placement {
    if (w + Atlas.padding > Atlas.size or h + Atlas.padding > Atlas.size) return null;
    for (self.atlases.items) |atlas| {
        if (try atlas.alloc(w, h)) |xy| return .{ .atlas = atlas, .x = xy[0], .y = xy[1] };
    }
    if (self.atlases.items.len >= Atlas.max_count) return null;
    try self.atlases.ensureUnusedCapacity(self.gpa, 1);
    const atlas = try Atlas.create(self.gpa);
    self.atlases.appendAssumeCapacity(atlas);
    const xy = try atlas.alloc(w, h) orelse return null;
    return .{ .atlas = atlas, .x = xy[0], .y = xy[1] };
}
