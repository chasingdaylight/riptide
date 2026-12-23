//! Saving a form, and then the project's resources.rc when the form is in
//! the project's folder (`code/resource_script.zig`; #21).

const std = @import("std");

const Design = @import("../designer/Design.zig");
const Frame = @import("Frame.zig");
const resource_script = @import("../code/resource_script.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

/// Saves `d`, then writes the resource script of the project it is in.
/// Returns null, or why the form was not saved, in `arena`; the status bar
/// says why the script was not.
pub fn save(fr: *Frame, d: *Design, io: Io, arena: Allocator) Allocator.Error!?[]const u8 {
    if (try d.save(io, arena)) |why| return why;
    const p = &(fr.projects.current orelse return null);
    const root = try fr.projects.absolute(arena, io, p.root);
    const file = try fr.projects.absolute(arena, io, d.sourcePath());
    if (!within(root, file)) return null;
    const outcome = try resource_script.update(arena, io, root);
    if (outcome == .written) fr.projects.markStale();
    if (try outcome.say(arena)) |why| fr.setStatus(why);
    return null;
}

/// Whether `file` is in the folder `root` or a folder of it, both absolute
pub fn within(root: []const u8, file: []const u8) bool {
    const r = std.mem.trimEnd(u8, root, "/\\");
    if (file.len <= r.len + 1 or !std.ascii.eqlIgnoreCase(file[0..r.len], r)) return false;
    return file[r.len] == '/' or file[r.len] == '\\';
}
