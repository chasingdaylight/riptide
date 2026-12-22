//! Cut, copy, paste and duplicate on the design surface. Controls go to the
//! clipboard as the text of a form's file in the form's language (Zig for a
//! form with no file yet), and come from a form's file in either.

const std = @import("std");

const App = @import("App.zig");
const clip = @import("../code/clip.zig");
const properties = @import("properties.zig");
const window = @import("window.zig");
const text_clipboard = @import("rstd").windows.clipboard;

const app = &App.app;

/// Whether the clipboard holds text that may be controls
pub fn hasText() bool {
    return text_clipboard.hasText();
}

/// Puts the selected controls on the clipboard. Returns whether it did.
pub fn copy() error{OutOfMemory}!bool {
    if (app.design.busy or app.design.session.selection.count() == 0) return false;
    properties.apply();
    var arena_state: std.heap.ArenaAllocator = .init(app.gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const picked = try app.design.session.selected(arena);
    const language = if (app.design.where) |where| where.language else .zig;
    const text = clip.write(arena, language, picked) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CommentInTheWay, error.Unwritable => {
            app.alert("The controls could not be written as a form's file. This is a bug of RIPTIDE.");
            return false;
        },
    };
    text_clipboard.setText(app.gpa, app.frame, text) catch |err| {
        switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.ClipboardBusy => app.alert("Another program has the clipboard open; try again."),
            error.SetFailed, error.InvalidUtf8 => app.alert("The clipboard did not take the controls."),
        }
        return false;
    };
    return true;
}

/// Puts the selected controls on the clipboard and removes them
pub fn cut() error{OutOfMemory}!void {
    if (!try copy()) return;
    try app.design.session.removeSelected();
    try window.shown();
}

/// Adds the controls of the form's file on the clipboard, selected
pub fn paste() error{OutOfMemory}!void {
    if (app.design.busy) return;
    properties.apply();
    const got = text_clipboard.getText(app.gpa, app.frame) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.ClipboardBusy => return app.alert("Another program has the clipboard open; try again."),
        error.InvalidUtf16 => return app.alert("The clipboard holds no controls: its text is not Unicode."),
    };
    const text = got orelse return;
    defer app.gpa.free(text);
    var arena_state: std.heap.ArenaAllocator = .init(app.gpa);
    defer arena_state.deinit();
    const controls = clip.parse(arena_state.allocator(), text) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NotAForm => return app.alert("The clipboard holds no controls: its text is not a form's file."),
    };
    try app.design.session.paste(controls);
    try window.shown();
}

/// Adds copies of the selected controls beside them
pub fn duplicate() error{OutOfMemory}!void {
    if (app.design.busy) return;
    properties.apply();
    try app.design.session.duplicateSelected();
    try window.shown();
}
