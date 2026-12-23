//! Text tabs follow their files (#443): when the window is activated, and
//! after RIPTIDE writes files or runs git (each marks the project stale),
//! the open documents' files are looked at again; one that changed on disk
//! is read again where it has no changes not saved, as the reference and
//! common editors do, and where it has some, a question over the window
//! asks whether to read it again and give them up, or keep them.

const std = @import("std");
const documents = @import("documents.zig");
const popup = @import("popup.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Document = documents.Document;
const core = ui.core;

const detail = "Yes gives up the changes not saved here; No keeps them.";

/// Looks at the open documents' files when something may have changed
/// them since the last look: reads again those without changes not saved,
/// and asks of the first with some.
pub fn check(fr: *Frame) Allocator.Error!void {
    const io = fr.io orelse return;
    const stales = fr.projects.stales();
    if (stales == fr.disk_checked and !fr.documents.stale) return;
    // the others wait for the answer
    if (fr.disk_asked != null) return;
    fr.disk_checked = stales;
    fr.documents.stale = false;
    for (fr.documents.list.items) |d| {
        if (!fr.documents.changedOnDisk(io, d)) continue;
        if (d.buf.isModified()) {
            fr.disk_asked = d;
            return;
        }
        try reload(fr, d);
    }
}

/// The question of the document `fr.disk_asked`, if one is asked, over
/// `window`; the answer reads its file again or keeps its changes.
pub fn build(fr: *Frame, s: *core.State, window: core.Bounds) core.Error!void {
    const d = fr.disk_asked orelse return;
    // the tab closed meanwhile
    if (std.mem.findScalar(*Document, fr.documents.list.items, d) == null) return done(fr);
    const title = try s.buildArena().print("{s} changed on disk. Read it again?", .{std.Io.Dir.path.basename(d.path)});
    const answer = try popup.ask(fr, s, title, detail, window) orelse return;
    if (answer == .yes) try reload(fr, d) else if (fr.io) |io| fr.documents.keep(io, d);
    done(fr);
}

/// The question answered: the other documents are looked at again.
fn done(fr: *Frame) void {
    fr.disk_asked = null;
    fr.documents.stale = true;
}

fn reload(fr: *Frame, d: *Document) Allocator.Error!void {
    const io = fr.io orelse return;
    fr.documents.reload(io, d) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => fr.setStatus("A file that changed on disk could not be read again."),
    };
}
