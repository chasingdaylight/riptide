//! The interface as a DLL, `riptide-ui.dll`, for the split build
//! (`-Dhot-reload`, #785): its one function gives the table. The window
//! looks for a new one while it runs (`gui/live.zig`).

const std = @import("std");
const layout = @import("rstd").layout;
const Interface = @import("gui/Interface.zig");
const layouts = @import("gui/layouts.zig");
const line = @import("gui/table.zig");

/// Fills `out`; false for want of memory. The window calls it before it
/// knows whether the DLL fits, so it keeps this form.
export fn riptideInterface(gpa: *const std.mem.Allocator, out: *line.Exports) callconv(.c) bool {
    out.* = .{
        .table = &Interface.table,
        .shared = layouts.shared(gpa.*) catch return false,
        .state = layout.hash(gpa.*, Interface) catch return false,
    };
    return true;
}
