//! The debugger in the window (#250): the engine as the window runs it,
//! its commands and what its events say, and the stopped thread's place.

pub const commands = @import("commands.zig");
pub const crash_dump = @import("crash_dump.zig");
pub const frames = @import("frames.zig");
pub const place = @import("place.zig");
pub const call_stack_sets = @import("call_stack_sets.zig");
pub const collections = @import("collections.zig");
pub const Evaluator = @import("Evaluator.zig");
pub const watch = struct {
    pub const cells = @import("watch/cells.zig");
    pub const table = @import("watch/table.zig");
    pub const views = @import("watch/views.zig");
    pub const Tables = @import("watch/Tables.zig");
    pub const toggle = @import("watch/toggle.zig");
};
pub const hover = struct {
    pub const Hover = @import("hover/Hover.zig");
    pub const at = @import("hover/at.zig");
    pub const expr_range = @import("hover/expr_range.zig");
    pub const floating = @import("hover/floating.zig");
    pub const follow = @import("hover/follow.zig");
    pub const tokens = @import("hover/tokens.zig");
};
pub const Offers = @import("Offers.zig");
pub const Debugger = @import("Debugger.zig");
pub const Engine = @import("Engine.zig");

test {
    _ = @import("_test/debugger.zig");
    _ = @import("_test/call_stack.zig");
    _ = @import("_test/watch.zig");
    _ = Offers;
    _ = @import("_test/lists.zig");
    _ = @import("_test/launch.zig");
    _ = @import("_test/stepping.zig");
    _ = @import("_test/stop_focus.zig");
    _ = @import("_test/targets.zig");
    _ = @import("_test/path_maps.zig");
    _ = @import("_test/margins.zig");
    _ = @import("_test/commit_value.zig");
    _ = @import("_test/cpp_library_views.zig");
    _ = @import("_test/memory.zig");
    _ = @import("_test/memory_find.zig");
    _ = @import("_test/go_to_memory.zig");
    _ = @import("_test/rich_hover.zig");
    _ = @import("_test/info_tables.zig");
    _ = @import("_test/hover.zig");
    _ = @import("_test/value_hover.zig");
    _ = @import("_test/disasm.zig");
    _ = @import("_test/exceptions.zig");
    _ = @import("_test/gdb_target.zig");
    _ = @import("_test/stop_values.zig");
    _ = @import("_test/returned.zig");
    _ = @import("_test/leave_frame.zig");
    _ = @import("_test/step_past.zig");
    _ = @import("_test/step_into_function.zig");
    _ = @import("_test/type_views.zig");
    _ = @import("_test/zig_types.zig");
    _ = @import("_test/entry_values.zig");
    _ = @import("_test/viz_views.zig");
    _ = @import("_test/dap.zig");
    _ = @import("_test/dap_group.zig");
    _ = @import("_test/dap_steps.zig");
    _ = @import("_test/own_adapter.zig");
    _ = @import("_test/wow64.zig");
    _ = @import("_test/attach.zig");
    _ = @import("_test/crash_dump.zig");
    _ = @import("_test/conditions.zig");
    _ = @import("_test/module_stops.zig");
}
