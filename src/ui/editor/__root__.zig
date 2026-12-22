//! The editor: a buffer of rstd's `text` shown and edited as the RAD
//! Debugger shows its code (docs/design.md, "The editor"; riptide#28).

const folds = @import("folds.zig");
const highlight = @import("highlight.zig");
const notes = @import("notes.zig");
const view = @import("view.zig");

pub const find = @import("find.zig");
pub const keys = @import("keys.zig");
pub const motion = @import("motion.zig");

pub const State = view.State;
pub const Params = view.Params;
pub const Result = view.Result;
pub const build = view.build;

pub const CodeColor = highlight.CodeColor;
pub const Span = highlight.Span;
pub const Highlighter = highlight.Highlighter;
pub const Indenter = highlight.Indenter;
pub const Note = notes.Note;
pub const Severity = notes.Severity;
pub const Fold = folds.Fold;
pub const Folder = folds.Folder;

test {
    _ = @import("_test/find.zig");
    _ = @import("_test/folds.zig");
    _ = @import("_test/keys.zig");
    _ = @import("_test/notes.zig");
    _ = @import("_test/view.zig");
}
