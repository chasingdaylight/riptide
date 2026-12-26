//! A file written for an agent, as a proposed edit accepted writes it
//! (#465) and as an ACP agent's `fs/write_text_file` does (#467): through
//! its buffer where it is open, the lines that differ replaced as one
//! step of its history, and saved; else on the disk, its folder made.

const std = @import("std");
const rstd = @import("rstd");
const Frame = @import("../Frame.zig");
const documents = @import("../documents.zig");
const file_edits = @import("../file_edits.zig");
const ide_files = @import("ide_files.zig");
const Saver = @import("../../saving/Saver.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const diff = rstd.text.diff;

/// Writes `text` to the file `path`, which is absolute, and saves it; why
/// not, where it failed.
pub fn save(fr: *Frame, arena: Allocator, path: []const u8, text: []const u8) Allocator.Error!?[]const u8 {
    const io = fr.io orelse return "RIPTIDE cannot write files here";
    if (ide_files.find(fr, path)) |d| {
        const reps = try replacements(arena, try d.buf.slice(arena, .{ .min = 0, .max = d.buf.len() }), text);
        if (reps.len != 0 and !try file_edits.apply(d, reps)) return "The file's text could not be replaced";
        fr.documents.save(io, d) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => |e| return try arena.print("Not saved: {s}", .{documents.notSaved(e)}),
        };
    } else {
        if (Io.Dir.path.dirname(path)) |dir| Io.Dir.cwd().createDirPath(io, dir) catch {};
        fr.documents.saver.save(arena, io, path, text) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => |e| return try arena.print("Not saved: {s}", .{Saver.why(e)}),
        };
        fr.documents.stale = true;
    }
    fr.projects.markStale();
    return null;
}

/// The replacements that make `old` into `new`, a run of lines each.
pub fn replacements(arena: Allocator, old: []const u8, new: []const u8) Allocator.Error![]rstd.text.Replacement {
    const ol = try diff.split(arena, old);
    const nl = try diff.split(arena, new);
    const rs = try diff.regions(arena, ol, nl);
    const starts = try arena.alloc(u64, ol.len + 1);
    starts[0] = 0;
    for (ol, 0..) |l, i| starts[i + 1] = starts[i] + l.len;
    const out = try arena.alloc(rstd.text.Replacement, rs.len);
    for (rs, out) |r, *o| o.* = .{
        .range = .{ .min = starts[r.old], .max = starts[r.old + r.old_len] },
        .text = try std.mem.concat(arena, u8, nl[r.new..][0..r.new_len]),
    };
    return out;
}
