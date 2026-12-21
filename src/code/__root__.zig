//! A form as code: its file in the project's language, read and edited
//! with tree-sitter

pub const syntax = @import("syntax.zig");

test {
    _ = @import("_test/syntax.zig");
}
