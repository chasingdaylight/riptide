//! The functions and source files that Step Into goes past (#867),
//! `step_past` in the user's file and the project's: each a pattern of
//! names, `function` or `file`. The RAD Debugger has no such list.

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const patterns = @import("../debug/engine/step_past.zig");
const settings_text = @import("../ide/settings_text.zig");

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;

pub const StepPast = patterns.StepPast;

/// An entry's name in the user's file and the project's.
pub const setting = "step_past";

/// The entry the config text's node `n` has, in `a`.
pub fn read(a: Allocator, n: *const Node) Allocator.Error!StepPast {
    return .{ .function = try settings_text.value(a, n, "function") orelse "", .file = try settings_text.value(a, n, "file") orelse "" };
}

/// `s` as config text.
pub fn write(arena: Allocator, s: StepPast) Allocator.Error![]const u8 {
    const n = try Node.new(arena, null, setting);
    if (s.function.len != 0) _ = try Node.new(arena, try Node.new(arena, n, "function"), s.function);
    if (s.file.len != 0) _ = try Node.new(arena, try Node.new(arena, n, "file"), s.file);
    return metadesk.text(arena, n);
}

test {
    _ = @import("_test/step_past.zig");
}
