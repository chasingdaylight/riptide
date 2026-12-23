//! Writing a project's resources.rc from the forms in its folder, for
//! `riptide resources` and after the designer saves a form (#21). Folders
//! whose names begin with a dot, and `zig-out` and `zig-pkg`, are left out.

const std = @import("std");

const files = @import("files.zig");
const read = @import("read.zig");
const resources = @import("resources.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

pub const Outcome = union(enum) {
    /// Written anew, or left as it was, with this many resources
    written: usize,
    unchanged: usize,
    /// No form names a resource and there is no script
    none,
    clash: resources.Clash,
    /// A form that could not be read, whose resources are not known; the
    /// script was left as it is
    unreadable: struct { path: []const u8, why: []const u8 },
    /// The script could not be written
    failed: []const u8,

    /// What happened, in `arena`; null when there is nothing to say
    pub fn say(self: Outcome, arena: Allocator) Allocator.Error!?[]const u8 {
        return switch (self) {
            .written, .unchanged, .none => null,
            .clash => |c| try arena.print(resources.file_name ++ " was not written: {s} and {s} would both be the resource {s}.", .{ c.a, c.b, c.name }),
            .unreadable => |u| try arena.print(resources.file_name ++ " was not written: {s} could not be read ({s}).", .{ u.path, u.why }),
            .failed => |why| try arena.print(resources.file_name ++ " could not be written: {s}.", .{why}),
        };
    }
};

/// Writes `root`'s resources.rc from the forms in it and its folders,
/// unless it says that already
pub fn update(arena: Allocator, io: Io, root: []const u8) Allocator.Error!Outcome {
    var dir = Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch |err| return .{ .failed = @errorName(err) };
    defer dir.close(io);
    var found: std.ArrayList([]const u8) = .empty;
    var walker = try dir.walkSelectively(arena);
    defer walker.deinit();
    while (walker.next(io) catch |err| return .{ .failed = @errorName(err) }) |entry| {
        if (entry.kind == .directory) {
            if (!skipped(entry.basename)) walker.enter(io, entry) catch |err| return .{ .failed = @errorName(err) };
            continue;
        }
        if (entry.kind != .file) continue;
        if (std.mem.endsWith(u8, entry.basename, ".form.zig") or std.mem.endsWith(u8, entry.basename, ".form.c")) {
            try found.append(arena, try arena.dupe(u8, entry.path));
        }
    }
    std.mem.sort([]const u8, found.items, {}, lessThan);

    var named: std.ArrayList(resources.Named) = .empty;
    for (found.items) |rel| {
        const where = files.paths(arena, rel) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // the walk found it by its ending
            error.NotAFormFile => unreachable,
        };
        var diagnostic: read.Diagnostic = .{};
        const source = files.load(arena, io, dir, &where, &diagnostic) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.CannotRead, error.Unreadable => return .{ .unreadable = .{ .path = rel, .why = diagnostic.message } },
        };
        const form = try arena.create(@TypeOf(source.form));
        form.* = source.form;
        try named.append(arena, .{ .dir = Io.Dir.path.dirname(rel) orelse "", .form = form });
    }
    const list = switch (try resources.collect(arena, named.items)) {
        .resources => |r| r,
        .clash => |c| return .{ .clash = c },
    };
    const text = try resources.script(arena, list);
    const old: ?[]const u8 = dir.readFileAlloc(io, resources.file_name, arena, .limited(1 << 20)) catch null;
    if (old) |o| {
        if (std.mem.eql(u8, o, text)) return .{ .unchanged = list.len };
    } else if (list.len == 0) return .none;
    dir.writeFile(io, .{ .sub_path = resources.file_name, .data = text }) catch |err| return .{ .failed = @errorName(err) };
    return .{ .written = list.len };
}

/// Whether the script of the project in `root` takes in the form in `file`,
/// both absolute: it is in the folder or one of its folders, but those
/// `update` skips
pub fn covers(root: []const u8, file: []const u8) bool {
    const r = std.mem.trimEnd(u8, root, "/\\");
    if (file.len <= r.len + 1 or !std.ascii.eqlIgnoreCase(file[0..r.len], r)) return false;
    if (file[r.len] != '/' and file[r.len] != '\\') return false;
    var it = std.mem.tokenizeAny(u8, Io.Dir.path.dirname(file[r.len + 1 ..]) orelse "", "/\\");
    while (it.next()) |folder| if (skipped(folder)) return false;
    return true;
}

fn skipped(name: []const u8) bool {
    return name.len == 0 or name[0] == '.' or std.mem.eql(u8, name, "zig-out") or std.mem.eql(u8, name, "zig-pkg");
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}
