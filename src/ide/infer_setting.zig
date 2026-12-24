//! Whether the debugger infers what a function was given from the code
//! where the debug information does not say (#632), the user file's
//! `infer_parameters`: on unless it is 0 or `false`.

const std = @import("std");
const settings_text = @import("settings_text.zig");

const Allocator = std.mem.Allocator;

pub const name = "infer_parameters";

/// The setting of the user file's `text`.
pub fn read(gpa: Allocator, text: []const u8) Allocator.Error!bool {
    return settings_text.readFlag(gpa, text, name, true);
}

/// `on` as config text; none for the default.
pub fn write(gpa: Allocator, on: bool) Allocator.Error![]u8 {
    return settings_text.writeFlag(gpa, name, on, true);
}
