//! The project's own code of the hello example: the form's events.
//! hello.gen.zig is written by RIPTIDE from hello.rform.

const std = @import("std");

const gen = @import("hello.gen.zig");

const HelloForm = gen.HelloForm;
const L = std.unicode.utf8ToUtf16LeStringLiteral;

const BM_GETCHECK = 0x00f0;
const BST_CHECKED = 1;

extern "user32" fn GetWindowTextW(hwnd: ?gen.HWND, text: [*]u16, capacity: c_int) callconv(.winapi) c_int;
extern "user32" fn SetWindowTextW(hwnd: ?gen.HWND, text: [*:0]const u16) callconv(.winapi) c_int;
extern "user32" fn SendMessageW(hwnd: ?gen.HWND, message: c_uint, wparam: usize, lparam: isize) callconv(.winapi) isize;
extern "user32" fn CharUpperW(text: [*:0]u16) callconv(.winapi) [*:0]u16;
extern "user32" fn DestroyWindow(hwnd: ?gen.HWND) callconv(.winapi) c_int;
extern "kernel32" fn GetModuleHandleW(name: ?[*:0]const u16) callconv(.winapi) ?gen.HINSTANCE;

fn greet(form: *HelloForm) void {
    var name: [64]u16 = undefined;
    const len: usize = @intCast(GetWindowTextW(form.name, &name, name.len));
    var text: [96:0]u16 = undefined;
    var writer: std.ArrayList(u16) = .initBuffer(&text);
    writer.appendSliceAssumeCapacity(L("Hello"));
    if (len != 0) {
        writer.appendSliceAssumeCapacity(L(", "));
        writer.appendSliceAssumeCapacity(name[0..len]);
    }
    writer.appendSliceAssumeCapacity(L("!"));
    text[writer.items.len] = 0;
    if (SendMessageW(form.loud, BM_GETCHECK, 0, 0) == BST_CHECKED) _ = CharUpperW(&text);
    _ = SetWindowTextW(form.greeting, &text);
}

fn close(form: *HelloForm) void {
    _ = DestroyWindow(form.hwnd);
}

pub fn main() u8 {
    var form: HelloForm = .{ .handlers = .{ .name_change = greet, .loud_click = greet, .close_click = close } };
    // 10: SW_SHOWDEFAULT
    form.create(GetModuleHandleW(null), 10) catch return 1;
    return @intCast(form.run());
}
