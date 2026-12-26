//! A form's files on disk: `NAME.form.zig`, or `NAME.form.c` and
//! `NAME.form.h`, read and written whole

const std = @import("std");

const Form = @import("../form/Form.zig");
const Layout = @import("Layout.zig");
const Source = @import("Source.zig");
const read = @import("read.zig");
const syntax = @import("syntax.zig");
const template = @import("template.zig");
const write = @import("write.zig");

const Io = std.Io;

/// Where a form's files are
pub const Paths = struct {
    language: syntax.Language,
    /// The file of each part (`Layout.Part`); Zig's header is empty
    paths: [2][]const u8,
    /// What the files are named by: `hello` of `hello.form.c`
    stem: []const u8,
    /// The identifier made of the stem, which C's names begin with
    name: []const u8,
};

/// The file names a form's files end with
pub const extensions = [_][]const u8{ ".form.zig", ".form.c", ".form.h" };

/// `path` without its form's ending, and the ending; null when it names no form's file
fn stemOf(path: []const u8) ?struct { []const u8, []const u8 } {
    for (extensions) |ext| {
        if (!std.ascii.endsWithIgnoreCase(path, ext)) continue;
        const base = path[0 .. path.len - ext.len];
        const stem = std.Io.Dir.path.basename(base);
        // the stem is written into a string of the template
        if (stem.len == 0 or std.mem.findAny(u8, stem, "\"\\\n") != null) return null;
        return .{ base, ext };
    }
    return null;
}

/// Whether `path` names a form's file
pub fn isFormFile(path: []const u8) bool {
    return stemOf(path) != null;
}

/// The form's files whose one is at `path`: the language and the files
/// come from its ending. Allocated in `arena`.
pub fn paths(arena: std.mem.Allocator, path: []const u8) error{ NotAFormFile, OutOfMemory }!Paths {
    const own = try arena.dupe(u8, path);
    const base, const ext = stemOf(own) orelse return error.NotAFormFile;
    const stem = std.Io.Dir.path.basename(base);
    const name = try arena.dupe(u8, stem);
    for (name) |*c| {
        if (!std.ascii.isAlphanumeric(c.*)) c.* = '_';
    }
    const ident = if (std.ascii.isDigit(name[0])) try arena.print("_{s}", .{name}) else name;
    if (std.mem.eql(u8, ext, ".form.zig")) return .{ .language = .zig, .paths = .{ own, "" }, .stem = stem, .name = ident };
    return .{
        .language = .c,
        .paths = .{ try arena.print("{s}.form.c", .{base}), try arena.print("{s}.form.h", .{base}) },
        .stem = stem,
        .name = ident,
    };
}

pub const LoadError = error{ CannotRead, Unreadable, OutOfMemory };

/// The form in the files, allocated in `arena`. On `error.Unreadable`,
/// `diagnostic` says why; on `error.CannotRead`, `diagnostic.part` says which file.
pub fn load(arena: std.mem.Allocator, io: Io, dir: Io.Dir, where: *const Paths, diagnostic: *read.Diagnostic) LoadError!Source {
    var texts: [2][]const u8 = .{ "", "" };
    for (where.paths, &texts, 0..) |path, *text, i| {
        if (path.len == 0) continue;
        text.* = dir.readFileAlloc(io, path, arena, .limited(1 << 24)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {
                diagnostic.* = .{ .part = @fromBackingInt(@intCast(i)), .message = @errorName(err) };
                return error.CannotRead;
            },
        };
    }
    return read.read(arena, where.language, texts, diagnostic);
}

/// The source of a new form: the empty template, read
pub fn new(arena: std.mem.Allocator, where: *const Paths) error{OutOfMemory}!Source {
    const texts = try template.texts(arena, where.language, where.stem, where.name);
    var diagnostic: read.Diagnostic = .{};
    return read.read(arena, where.language, texts, &diagnostic) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // the template is the writer's own: a broken invariant
        error.Unreadable => std.debug.panic("the template of a form is unreadable: {s}", .{diagnostic.message}),
    };
}

pub const SaveError = error{ Unwritable, CommentInTheWay, OutOfMemory };

/// `form` written into `source`'s texts and read back, checked to say what
/// `form` says. The result's controls and menu items carry `form`'s IDs, so it is the base
/// of the next save, and its tab order names them by those; its texts are in
/// `arena`, even those that did not change, so `source` may go. `error.Unwritable`
/// when what was written does not read back as `form`; the files are then left
/// as they are.
pub fn update(arena: std.mem.Allocator, source: *const Source, form: *const Form) SaveError!Source {
    var texts = try write.write(arena, source, form);
    // a text the form did not change is still `source`'s
    for (&texts, source.texts) |*text, old| {
        if (text.ptr == old.ptr) text.* = try arena.dupe(u8, old);
    }
    var diagnostic: read.Diagnostic = .{};
    var result = read.read(arena, source.language, texts, &diagnostic) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unreadable => return error.Unwritable,
    };
    if (!Form.same(&result.form, form)) return error.Unwritable;
    const controls = try arena.dupe(Form.Control, result.form.controls);
    for (controls, form.controls) |*c, *f| c.id = f.id;
    // and its tab order names them by those
    if (result.form.tab_order) |read_ids| {
        const ids = try arena.alloc(u32, read_ids.len);
        for (read_ids, ids) |read_id, *id| {
            for (result.form.controls, form.controls) |*r, *f| {
                if (r.id == read_id) id.* = f.id;
            }
        }
        result.form.tab_order = ids;
    }
    result.form.controls = controls;
    const items = try arena.dupe(Form.menus.Item, result.form.menu);
    for (items, form.menu) |*item, *f| item.id = f.id;
    result.form.menu = items;
    return result;
}

/// Writes the files of `source` that differ from `before` (all of them when it is null)
pub fn store(io: Io, dir: Io.Dir, where: *const Paths, source: *const Source, before: ?*const Source) Io.Dir.WriteFileError!void {
    for (where.paths, source.texts, 0..) |path, text, i| {
        if (path.len == 0) continue;
        if (before) |b| {
            if (std.mem.eql(u8, b.texts[i], text)) continue;
        }
        try dir.writeFile(io, .{ .sub_path = path, .data = text });
    }
}
