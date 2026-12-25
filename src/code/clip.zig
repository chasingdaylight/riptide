//! Controls on the clipboard as the text of a form's file, in the language
//! of the form they come from: a form named `clipboard` that holds them, as
//! the writer writes a new form, so that they paste into a form of either
//! language or into a text editor. C's header and source are one text, the
//! header first; the reader takes that text as both.

const std = @import("std");

const Form = @import("../form/Form.zig");
const files = @import("files.zig");
const read = @import("read.zig");
const syntax = @import("syntax.zig");

/// What the clipboard's form is named by
pub const stem = "clipboard";

/// The most text read from the clipboard as a form
pub const max_text = 1 << 20;

/// `controls`, which have no `Form.problem` together but for the pages they
/// are on of tab controls left out, as the text of a form's file in
/// `language`; allocated in `arena`. Those go on no page.
pub fn write(arena: std.mem.Allocator, language: syntax.Language, controls: []const Form.Control) files.SaveError![]const u8 {
    const where: files.Paths = .{ .language = language, .paths = .{ "", "" }, .stem = stem, .name = stem };
    const base = try files.new(arena, &where);
    const copies = try arena.dupe(Form.Control, controls);
    const form: Form = .{ .controls = copies };
    for (copies, 0..) |*control, i| {
        if (form.pageProblem(i) == null) continue;
        control.tab = "";
        control.page = 0;
    }
    const written = try files.update(arena, &base, &form);
    return switch (language) {
        .zig => written.texts[0],
        .c => std.mem.concat(arena, u8, &.{ written.texts[1], "\n", written.texts[0] }),
    };
}

/// The controls of the form's file in `text`, in either language;
/// allocated in `arena`. `error.NotAForm` when it holds none.
pub fn parse(arena: std.mem.Allocator, text: []const u8) error{ NotAForm, OutOfMemory }![]const Form.Control {
    if (text.len > max_text) return error.NotAForm;
    for ([_]syntax.Language{ .zig, .c }) |language| {
        var diagnostic: read.Diagnostic = .{};
        const texts: [2][]const u8 = .{ text, if (language == .c) text else "" };
        const source = read.read(arena, language, texts, &diagnostic) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Unreadable => continue,
        };
        return source.form.controls;
    }
    return error.NotAForm;
}
