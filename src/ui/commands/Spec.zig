//! A command's entry in a table of commands: the name it is queued and
//! bound by, the name shown for it, what it does, and the words and lists
//! that find it.
//!
//! After `RD_CmdKindInfo`, the columns of `RD_CmdTable`
//! (`src/raddbg/raddbg.mdesk`), `rd_cmd_kind_info_from_string` and
//! `rd_display_from_code_name` (`src/raddbg/raddbg_core.c`), commit d33d0a49
//! of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const icons = @import("../icons/__root__.zig");

const Spec = @This();

/// `string`
name: []const u8,
/// `display_name`
display_name: []const u8,
/// `canonical_icon`, drawn before the name in menus and listers.
icon: ?icons.Kind = null,
description: []const u8 = "",
/// More words to find it by, separated by commas.
search_tags: []const u8 = "",
/// The lists it is in besides the palette's, each in braces
/// (`{tab_commands}`).
filter_tags: []const u8 = "",
/// The palette lists it (`RD_CmdKindFlag_ListInUI`).
list_in_ui: bool = true,

/// The entry of `table` named `name` (`rd_cmd_kind_info_from_string`).
pub fn fromName(table: []const Spec, name: []const u8) ?*const Spec {
    for (table) |*s| if (std.mem.eql(u8, s.name, name)) return s;
    return null;
}

/// Whether `filter_tags` has `{tag}`.
pub fn hasFilterTag(self: *const Spec, tag: []const u8) bool {
    var it = std.mem.tokenizeAny(u8, self.filter_tags, "{}");
    while (it.next()) |t| if (std.mem.eql(u8, t, tag)) return true;
    return false;
}
