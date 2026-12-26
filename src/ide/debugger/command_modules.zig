//! The files that have the debugger's commands, for the window's table of
//! commands, their status and their run: each has a `Kind` of the names,
//! its `specs`, `status` and `run`.

const std = @import("std");
const ui = @import("../../ui/__root__.zig");
const attach = @import("attach.zig");
const breakpoint_commands = @import("breakpoint_commands.zig");
const commands = @import("commands.zig");
const crash_dump = @import("crash_dump.zig");
const leave_frame = @import("leave_frame.zig");
const step_into_function = @import("step_into_function.zig");
const path_map_commands = @import("path_map_commands.zig");
const target_commands = @import("target_commands.zig");
const Frame = @import("../Frame.zig");

const modules = .{ commands, step_into_function, leave_frame, target_commands, attach, crash_dump, breakpoint_commands, path_map_commands };

pub const specs = blk: {
    var out: []const ui.commands.Spec = &.{};
    for (modules) |m| out = out ++ m.specs;
    break :blk out[0..out.len].*;
};

/// Whether the command `name` can run now; null where it is none of these.
pub fn status(fr: *Frame, name: []const u8) ?ui.commands.Availability.Status {
    inline for (modules) |m| if (std.meta.stringToEnum(m.Kind, name)) |k| return m.status(fr, k);
    return null;
}

/// Runs the command `name`; false where it is none of these.
pub fn run(fr: *Frame, name: []const u8, regs: ui.commands.Regs, arena: std.mem.Allocator) std.mem.Allocator.Error!bool {
    inline for (modules) |m| if (std.meta.stringToEnum(m.Kind, name)) |k| {
        try m.run(fr, k, regs, arena);
        return true;
    };
    return false;
}
