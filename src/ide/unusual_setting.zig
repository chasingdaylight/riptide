//! Which unusual characters the editor marks, the user file's
//! `unusual_characters` (#598): `all`, everything outside ASCII;
//! `relaxed`, in comments, strings and prose only what hides or misleads;
//! `misleading`, only what cannot be seen or looks like ASCII. A text tab
//! can still mark none (`text_settings.unusual_setting`).

const std = @import("std");
const editor = @import("../ui/__root__.zig").editor;
const settings_text = @import("settings_text.zig");

const Allocator = std.mem.Allocator;

pub const name = "unusual_characters";

pub const Marking = editor.unusual.Marking;

pub fn label(m: Marking) []const u8 {
    return switch (m) {
        .all => "All",
        .relaxed => "Relaxed",
        .misleading => "Misleading Only",
    };
}

/// The setting of the user file's `text`.
pub fn read(gpa: Allocator, text: []const u8) Allocator.Error!Marking {
    return settings_text.readChoice(Marking, gpa, text, name, .relaxed);
}

/// `m` as config text; none for `relaxed`.
pub fn write(gpa: Allocator, m: Marking) Allocator.Error![]u8 {
    return settings_text.writeChoice(gpa, name, m, .relaxed);
}
