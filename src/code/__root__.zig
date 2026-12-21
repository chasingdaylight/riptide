//! A form as code: its file in the project's language, read and edited
//! with tree-sitter, and the standard files every form uses

pub const standard = @import("standard.zig");
pub const syntax = @import("syntax.zig");

test {
    _ = @import("_test/standard.zig");
    _ = @import("_test/syntax.zig");
}
