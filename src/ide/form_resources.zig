//! Saving a form, its files' documents (#146), and then the project's
//! resources.rc when the form is in the project's folder and not in one
//! the script skips (`code/resource_script.zig`; #21).

const std = @import("std");

const Design = @import("../designer/Design.zig");
const documents = @import("documents.zig");
const Frame = @import("Frame.zig");
const resource_script = @import("../code/resource_script.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// Saves `d`'s files, then writes the resource script of the project it is
/// in. Returns null, or why the form was not saved, in `arena`; the status
/// bar says why the script was not.
pub fn save(fr: *Frame, d: *Design, io: Io, arena: Allocator) Allocator.Error!?[]const u8 {
    const where = d.where orelse return "The form has no file yet.";
    for (where.paths) |path| {
        if (path.len == 0) continue;
        const doc = fr.documents.find(path) orelse continue;
        fr.documents.save(io, doc) catch |err| return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            else => |e| try arena.print("{s} was not saved: {s}", .{ path, documents.notSaved(e) }),
        };
    }
    const p = &(fr.projects.current orelse return null);
    const root = try fr.projects.absolute(arena, io, p.root);
    const file = try fr.projects.absolute(arena, io, d.sourcePath());
    if (!resource_script.covers(root, file)) return null;
    const outcome = try resource_script.update(arena, io, root);
    if (outcome == .written) fr.projects.markStale();
    if (try outcome.say(arena)) |why| fr.setStatus(why);
    return null;
}
