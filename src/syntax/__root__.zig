//! The editor's knowledge of a file's language: its syntax tree from
//! tree-sitter, kept up to date as the text is edited, and the highlights,
//! folds and indentation its grammar's queries give (riptide#29).

pub const Layers = @import("Layers.zig");
pub const markdown = @import("markdown.zig");
pub const Query = @import("Query.zig");
pub const Syntax = @import("Syntax.zig");
pub const languages = @import("languages.zig");

pub const Language = languages.Language;
pub const Queries = languages.Queries;

test {
    _ = markdown;
    _ = @import("_test/syntax.zig");
    _ = @import("_test/c_folds.zig");
    _ = @import("_test/job.zig");
    _ = @import("_test/layers.zig");
}
