//! The project's own code of the hello example: the functions that handle
//! the form's events, which hello.form.zig names.

const std = @import("std");
const win32 = @import("rstd").win32.everything;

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
    _ = win32.DestroyWindow(form.hwnd);
}
