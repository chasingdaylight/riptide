//! Whether a crash dump written has all the program's memory (#704), the
//! user file's `full_memory_crash_dumps`: off unless it is 1 or `true`.

const std = @import("std");
const settings_text = @import("settings_text.zig");

const Allocator = std.mem.Allocator;

pub const name = "full_memory_crash_dumps";

/// The setting of the user file's `text`.
pub fn read(gpa: Allocator, text: []const u8) Allocator.Error!bool {
    return settings_text.readFlag(gpa, text, name, false);
}

/// `on` as config text; none for the default.
pub fn write(gpa: Allocator, on: bool) Allocator.Error![]u8 {
    return settings_text.writeFlag(gpa, name, on, false);
}
