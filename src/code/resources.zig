//! The project's resource script, `resources.rc`, which RIPTIDE writes: the
//! icons its forms name, each by a path relative to the form's file, under
//! names it makes of those paths (`Form.resource_paths`; emanspeaks,
//! 2026-12-22; #196).

const std = @import("std");

const Form = @import("../form/Form.zig");

const paths = Form.resource_paths;

const Allocator = std.mem.Allocator;

pub const file_name = "resources.rc";

/// A resource of the script
pub const Resource = struct {
    name: []const u8,
    kind: paths.Kind,
    /// Its file, relative to the script's folder, with forward slashes
    file: []const u8,
};

/// A form, and its folder relative to the script's, with forward slashes; empty for the same
pub const Named = struct { dir: []const u8, form: *const Form };

/// Two files that would have one name
pub const Clash = struct { name: []const u8, a: []const u8, b: []const u8 };

pub const Collected = union(enum) {
    /// By name
    resources: []const Resource,
    clash: Clash,
};

/// The resources `forms` name, each once, by name; or two files that
/// would have one name
pub fn collect(arena: Allocator, forms: []const Named) Allocator.Error!Collected {
    var list: std.ArrayList(Resource) = .empty;
    for (forms) |f| {
        const path = f.form.icon;
        if (path.len == 0) continue;
        const r: Resource = .{ .name = try paths.name(arena, path), .kind = .icon, .file = try joined(arena, f.dir, path) };
        const had = for (list.items) |h| {
            if (std.mem.eql(u8, h.name, r.name)) break h;
        } else null;
        if (had) |h| {
            if (!std.ascii.eqlIgnoreCase(h.file, r.file)) return .{ .clash = .{ .name = r.name, .a = h.file, .b = r.file } };
        } else try list.append(arena, r);
    }
    std.mem.sort(Resource, list.items, {}, byName);
    return .{ .resources = list.items };
}

fn byName(_: void, a: Resource, b: Resource) bool {
    return std.mem.lessThan(u8, a.name, b.name);
}

/// `path` in the folder `dir`, with forward slashes, its `.` and the `..`
/// that follow a folder taken out
pub fn joined(arena: Allocator, dir: []const u8, path: []const u8) Allocator.Error![]u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    for ([_][]const u8{ dir, path }) |p| {
        var it = std.mem.tokenizeAny(u8, p, "/\\");
        while (it.next()) |part| {
            if (std.mem.eql(u8, part, ".")) continue;
            if (std.mem.eql(u8, part, "..") and parts.items.len != 0 and !std.mem.eql(u8, parts.items[parts.items.len - 1], "..")) {
                _ = parts.pop();
                continue;
            }
            try parts.append(arena, part);
        }
    }
    return std.mem.join(arena, "/", parts.items);
}

/// The script's text
pub fn script(arena: Allocator, resources: []const Resource) Allocator.Error![]u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    const w = &out.writer;
    w.writeAll(
        \\// The icons the forms name, written by RIPTIDE (`riptide resources`)
        \\// whenever a form is saved: it is written again, not edited.
        \\
    ) catch return error.OutOfMemory;
    for (resources) |r| w.print("{s} {s} \"{s}\"\n", .{ r.name, switch (r.kind) {
        .icon => "ICON",
        .bitmap => "BITMAP",
    }, r.file }) catch return error.OutOfMemory;
    return out.written();
}
