//! The hello example in Zig: shows the form of hello.form.zig, whose events
//! hello.zig handles.

const win32 = @import("rstd").win32.everything;

const hello = @import("hello.form.zig");
const riptide_form = @import("riptide_form.zig");

pub fn main() u8 {
    var controls: [hello.form.controls.len]?win32.HWND = @splat(null);
    var form: riptide_form.Instance = .{ .desc = &hello.form, .controls = &controls };
    form.create(win32.GetModuleHandleW(null), win32.SW_SHOWDEFAULT) catch return 1;
    return form.run();
}
