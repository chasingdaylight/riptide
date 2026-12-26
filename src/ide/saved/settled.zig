//! What a reload that changes a layout waits for (#787): what has no
//! written form and would be lost, all of it over in a moment or ended by
//! the user, a question asked or a list open. All else is written, or
//! begins again with nothing lost.

const std = @import("std");
const popup = @import("../popup.zig");
const Frame = @import("../Frame.zig");

/// What `fr` is in the middle of, for the status bar to say after "waits
/// until"; null where its state can be written.
pub fn waitsUntil(fr: *const Frame) ?[]const u8 {
    if (popup.open(fr) or fr.close_asked != null or fr.close_answer != null) return "the question asked is answered";
    if (fr.menu_open) return "the menu is closed";
    if (fr.exit_requested) return "RIPTIDE is closed";
    if (fr.lister.open or fr.rebind.active) return "the open list is closed";
    if (fr.queue.head < fr.queue.items.items.len) return "the commands given have run";
    if (fr.documents.loads.items.len != 0) return "the files opened are read";
    if (fr.new_project.process != null) return "the new project is made";
    if (fr.session.job != null) return "the session is written";
    if (fr.packages.job != null) return "the package is there";
    if (fr.git_writes.query != null) return "git is done";
    if (fr.projects.current) |*p| if (p.build.tests_running) return "the tests have run";
    const a = &fr.assist;
    if (a.format.pending != null or a.nav.pending != null or a.actions.pending != null or a.actions.command != null) return "the language server has answered";
    for (fr.servers.running.values) |r| if (r) |x| if (x.server.asked.items.len != 0) return "the language server's edits are made";
    const d = &fr.debugger;
    if (d.memory_search) |j| if (!j.finished()) return "the search of the program's memory has ended";
    if (d.cmds.items.len != 0 or d.deferred.items.len != 0 or d.msgs.items.len != 0) return "the debugger has its commands";
    // its sessions have no written form yet (#842)
    if (d.dap.members.items.len != 0) return "the debug adapter's session has ended";
    return null;
}
