//! The commands that ask the language server about the code at the cursor
//! of a text tab, and the Code menu; Ctrl+Space and Ctrl+Shift+Space, as
//! Visual Studio binds them.

const std = @import("std");
const ask = @import("assist/ask.zig");
const follow = @import("assist/follow.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Spec = ui.commands.Spec;

pub const Kind = enum { complete, signature_help };

pub const specs = [_]Spec{
    .{ .name = "complete", .display_name = "Complete Word", .description = "Lists what the language server would put at the cursor.", .search_tags = "completion,intellisense,suggest" },
    .{ .name = "signature_help", .display_name = "Parameter Info", .description = "Shows the parameters of the call the cursor is in.", .search_tags = "signature,call,intellisense" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The Code menu's commands, and their letters.
pub const menu = [_][]const u8{ "complete", "signature_help" };
pub const menu_codepoints = [_]u21{ 'w', 'p' };

comptime {
    std.debug.assert(menu.len == menu_codepoints.len);
}

/// Runs `kind` in the text tab `id`.
pub fn run(fr: *Frame, kind: Kind, id: u64, arena: Allocator) Allocator.Error!void {
    const t = fr.textTab(id) orelse return;
    const doc = fr.documents.find(t.expr) orelse return;
    if (ask.serverOf(fr, doc) == null) return fr.setStatus("No language server runs for this file");
    const as = &fr.assist;
    if (as.tab != t.id) {
        try as.closeAll(fr);
        as.tab = t.id;
    }
    switch (kind) {
        .complete => {
            as.dismissed = std.math.maxInt(u64);
            try follow.askCompletion(fr, arena, doc, follow.wordStart(&doc.buf, doc.buf.primarySelection().cursor));
        },
        .signature_help => try follow.askCall(fr, arena, doc),
    }
}
