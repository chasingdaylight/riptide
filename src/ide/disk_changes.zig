//! Text tabs follow their files (#443): when the window is activated,
//! after RIPTIDE writes files or runs git (each marks the project stale),
//! and as the programs of the Terminal tabs write to their screens (#722),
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

/// What the terminals' output asks for: a program in one, a coding agent
/// above all, may write files while the window stays activated.
pub const Watch = struct {
    /// Output came that was not followed by a last look.
    pending: bool = false,
    /// Some of it was an agent's.
    agent: bool = false,
    wrote_us: u64 = 0,
    looked_us: u64 = 0,
};

/// How often the files are looked at while output comes, and how long it
/// rests before the last look.
pub const watch_us = std.time.us_per_s;

/// Has the open files looked at each second while a terminal's program
/// writes to its screen and once after it rests; the project's files too
/// then, where it was an agent.
pub fn watch(fr: *Frame, now_us: u64) void {
    const w = &fr.terminal_watch;
    if (fr.terminals.wrote) |by| {
        fr.terminals.wrote = null;
        w.pending = true;
        w.wrote_us = now_us;
        w.agent = w.agent or by == .agent;
    }
    if (!w.pending) return;
    if (now_us -| w.wrote_us >= watch_us) {
        fr.documents.stale = true;
        if (w.agent) fr.projects.markStale();
        w.* = .{ .looked_us = now_us };
        return;
    }
    if (now_us -| w.looked_us >= watch_us) {
        fr.documents.stale = true;
        w.looked_us = now_us;
    }
    fr.redrawIn(watch_us);
}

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
        if (d.buf.isModified() and !fr.documents.sameOnDisk(io, d)) {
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
