//! The edits a language server asks for (`workspace/applyEdit`), as the
//! commands it runs for code actions do (#317): made as a rename's are
//! (`navigate.applyEdit`), and the server told whether they were.

const std = @import("std");
const navigate = @import("navigate.zig");
const project_mod = @import("../../project/__root__.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Language = project_mod.Settings.Language;

/// Makes the edits each server asked for since the last frame.
pub fn poll(fr: *Frame, arena: Allocator) Allocator.Error!void {
    for (std.enums.values(Language)) |lang| {
        const server = fr.servers.get(lang) orelse continue;
        while (server.takeEdit()) |asked| {
            var e = asked;
            defer e.deinit();
            const made = try navigate.applyEdit(fr, arena, e.edits, "language server's command");
            // no edits at all are made by doing nothing
            const applied = if (made) |n| n != 0 or e.edits.len == 0 else false;
            try server.answerEdit(e.id, applied, if (made == null) "a form has changes not saved" else "the edits changed nothing");
        }
    }
}
