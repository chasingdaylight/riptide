//! The project's own code of the hello example: the functions that handle
//! the forms' events, which hello.form.zig and clear.form.zig name.

const std = @import("std");
const win32 = @import("rstd").win32.everything;

const clear = @import("clear.form.zig");
const hello = @import("hello.form.zig");
const riptide_form = @import("riptide_form.zig");

const L = std.unicode.utf8ToUtf16LeStringLiteral;

pub fn greet(form: *riptide_form.Instance) void {
    var name: [64:0]u16 = undefined;
    const len: usize = @intCast(win32.GetWindowTextW(form.control(hello.Control.name), &name, name.len));
    var text: [96:0]u16 = undefined;
    var writer: std.ArrayList(u16) = .initBuffer(&text);
    writer.appendSliceAssumeCapacity(L("Hello"));
    if (len != 0) {
        writer.appendSliceAssumeCapacity(L(", "));
        writer.appendSliceAssumeCapacity(name[0..len]);
    }
    writer.appendSliceAssumeCapacity(L("!"));
    text[writer.items.len] = 0;
    if (win32.SendMessageW(form.control(hello.Control.loud), win32.BM_GETCHECK, 0, 0) == @backingInt(win32.BST_CHECKED)) _ = win32.CharUpperW(&text);
    _ = win32.SetWindowTextW(form.control(hello.Control.greeting), &text);
}

pub fn close(form: *riptide_form.Instance) void {
    form.close(0);
}

/// What the dialog's buttons give `showModal`
const cleared = 1;

/// Asks, in a modal dialog, whether to clear the name, and clears it if so
pub fn askClear(form: *riptide_form.Instance) void {
    var controls: [clear.form.controls.len]?win32.HWND = @splat(null);
    var dialog: riptide_form.Instance = .{ .desc = &clear.form, .controls = &controls };
    const result = dialog.showModal(win32.GetModuleHandleW(null), form, win32.SW_SHOWNORMAL) catch return;
    if (result == cleared) _ = win32.SetWindowTextW(form.control(hello.Control.name), L(""));
}

pub fn clearName(form: *riptide_form.Instance) void {
    form.close(cleared);
}

pub fn keepName(form: *riptide_form.Instance) void {
    form.close(0);
}
