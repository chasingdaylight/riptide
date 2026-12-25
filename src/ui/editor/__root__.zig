//! The editor: a buffer of rstd's `text` shown and edited as the RAD
//! Debugger shows its code (docs/design.md, "The editor"; riptide#28),
//! and what floats over it: completion, the call helper and hover.

const annotations = @import("annotations.zig");
const folds = @import("folds.zig");
const highlight = @import("highlight.zig");
const view = @import("view.zig");

pub const call_helper = @import("call_helper.zig");
pub const completion_list = @import("completion_list.zig");
pub const debug_margins = @import("debug_margins.zig");
pub const find = @import("find.zig");
pub const hover_box = @import("hover_box.zig");
pub const keys = @import("keys.zig");
pub const motion = @import("motion.zig");
pub const notes = @import("notes.zig");
pub const unusual = @import("unusual.zig");
pub const wrap = @import("wrap.zig");

pub const Saved = @import("Saved.zig");
pub const State = view.State;
pub const Params = view.Params;
pub const Result = view.Result;
pub const Hover = view.Hover;
pub const build = view.build;

pub const CodeColor = highlight.CodeColor;
pub const Span = highlight.Span;
pub const Highlighter = highlight.Highlighter;
pub const Indenter = highlight.Indenter;
pub const fromPaint = highlight.fromPaint;
pub const paintOver = highlight.paintOver;
pub const Note = notes.Note;
pub const Severity = notes.Severity;
pub const Annotation = annotations.Annotation;
pub const Fold = folds.Fold;
pub const Folder = folds.Folder;

test {
    _ = @import("_test/annotations.zig");
    _ = @import("_test/assist.zig");
    _ = @import("_test/cursors.zig");
    _ = @import("_test/debug_margins.zig");
    _ = @import("_test/find.zig");
    _ = @import("_test/folds.zig");
    _ = @import("_test/keys.zig");
    _ = @import("_test/notes.zig");
    _ = @import("_test/saved.zig");
    _ = @import("_test/view.zig");
    _ = @import("_test/wrap.zig");
}
