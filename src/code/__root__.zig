//! A form as code: its file in the project's language, read and edited
//! with tree-sitter, and the standard files every form uses

pub const Layout = @import("Layout.zig");
pub const Source = @import("Source.zig");
pub const clip = @import("clip.zig");
pub const files = @import("files.zig");
pub const read = @import("read.zig");
pub const resource_script = @import("resource_script.zig");
pub const resources = @import("resources.zig");
pub const standard = @import("standard.zig");
pub const syntax = @import("syntax.zig");
pub const template = @import("template.zig");
pub const write = @import("write.zig");

test {
    _ = @import("_test/c_names.zig");
    _ = @import("_test/clip.zig");
    _ = @import("_test/common_controls.zig");
    _ = @import("_test/read.zig");
    _ = @import("_test/anchors.zig");
    _ = @import("_test/settings.zig");
    _ = @import("_test/events.zig");
    _ = @import("_test/files.zig");
    _ = @import("_test/menu.zig");
    _ = @import("_test/menu_in_place.zig");
    _ = @import("_test/pages.zig");
    _ = @import("_test/resources.zig");
    _ = @import("_test/ranges.zig");
    _ = @import("_test/standard.zig");
    _ = @import("_test/syntax.zig");
    _ = @import("_test/tab_order.zig");
    _ = @import("_test/write.zig");
}
