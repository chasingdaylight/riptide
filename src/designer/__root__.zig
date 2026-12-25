//! The designer: a form being edited, apart from any window

pub const Design = @import("Design.zig");
pub const Link = @import("Link.zig");
pub const Saved = @import("Saved.zig");
pub const Selection = @import("Selection.zig");
pub const Session = @import("Session.zig");
pub const Steps = @import("Steps.zig");
pub const arrange = @import("arrange.zig");
pub const form_handles = @import("form_handles.zig");
pub const geometry = @import("geometry.zig");
pub const marks = @import("marks.zig");
pub const order = @import("order.zig");
pub const preview = @import("preview.zig");
pub const properties = @import("properties.zig");
pub const remove_question = @import("remove_question.zig");
pub const scroll = @import("scroll.zig");
pub const tab_order_mode = @import("tab_order_mode.zig");

test {
    _ = geometry;
    _ = @import("_test/arrange.zig");
    _ = @import("_test/c_names.zig");
    _ = @import("_test/clear_place.zig");
    _ = @import("_test/copy_carries.zig");
    _ = @import("_test/design.zig");
    _ = @import("_test/docking.zig");
    _ = @import("_test/form_handles.zig");
    _ = @import("_test/group.zig");
    _ = @import("_test/group_box.zig");
    _ = @import("_test/linked_undo.zig");
    _ = @import("_test/marks.zig");
    _ = @import("_test/menu.zig");
    _ = @import("_test/order.zig");
    _ = @import("_test/page_question.zig");
    _ = @import("_test/pages.zig");
    _ = @import("_test/paste.zig");
    _ = @import("_test/preview.zig");
    _ = @import("_test/properties.zig");
    _ = @import("_test/saved.zig");
    _ = @import("_test/scroll.zig");
    _ = @import("_test/selection.zig");
    _ = @import("_test/session.zig");
    _ = @import("_test/status_bar.zig");
    _ = @import("_test/undo.zig");
}
