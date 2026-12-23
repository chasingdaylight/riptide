//! A Git Diff tab's hunk staged, unstaged or discarded (#384): the hunk's
//! patch (`git.hunk`) given to `git apply`, on the index or the working
//! tree (`git_actions.zig`); discarding is asked about first.

const std = @import("std");
const git_actions = @import("git_actions.zig");
const git_diff_view = @import("git_diff_view.zig");
const project_mod = @import("../project/__root__.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const hunk = project_mod.git.hunk;
const Spec = ui.commands.Spec;

pub const Kind = enum { git_stage_hunk, git_unstage_hunk, git_discard_hunk };

pub const specs = [_]Spec{
    .{ .name = "git_stage_hunk", .display_name = "Stage Hunk", .description = "Stages the hunk of a changed file's diff that the cursor is in.", .search_tags = "git,add,stage,hunk,patch" },
    .{ .name = "git_unstage_hunk", .display_name = "Unstage Hunk", .description = "Takes the hunk of a staged diff that the cursor is in out of the index.", .search_tags = "git,unstage,hunk,patch" },
    .{ .name = "git_discard_hunk", .display_name = "Discard Hunk", .description = "Gives up the changes of the hunk the cursor is in; asked about first.", .search_tags = "git,discard,revert,hunk,patch" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// Runs `kind` for the Git Diff tab `tab` (the first one shown where it is
/// none), on the hunk of the line numbered `string` from 0, or of its
/// cursor's.
pub fn run(fr: *Frame, kind: Kind, tab: u64, string: []const u8) Allocator.Error!void {
    const at = (try git_diff_view.at(fr, tab)) orelse return fr.setStatus("Open a file's diff from the Git view first");
    const e = at.entry;
    if (e.state != .read) return fr.setStatus("The diff has not been read yet");
    const line = if (string.len != 0) std.fmt.parseInt(usize, string, 10) catch return else at.line orelse return fr.setStatus("Put the cursor in a hunk of the diff");
    const h = hunk.of(e.lines, line) orelse return fr.setStatus("Put the cursor in a hunk of the diff");
    if (kind == .git_unstage_hunk and e.file.group != .staged) return fr.setStatus("Only a staged diff's hunks are unstaged");
    if (kind != .git_unstage_hunk and e.file.group != .changed) return fr.setStatus("Only a changed file's hunks are staged or discarded");
    var arena_state: std.heap.ArenaAllocator = .init(fr.git_writes.gpa);
    defer arena_state.deinit();
    const p = try hunk.patch(arena_state.allocator(), e.lines, h);
    try git_actions.request(fr, switch (kind) {
        .git_stage_hunk => .stage_hunk,
        .git_unstage_hunk => .unstage_hunk,
        .git_discard_hunk => .discard_hunk,
    }, p);
}
