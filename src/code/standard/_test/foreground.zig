//! Keeps the tests' windows off the user's screen: they are made on a desktop
//! of the test's own, which is never the one shown, so none can become the
//! foreground window or get what is typed, whatever takes the focus.

const std = @import("std");
const win32 = @import("rstd").win32.everything;

pub const Error = error{NoOwnDesktop};

var on_own_desktop = false;

/// Puts this thread on a desktop of the program's own, once; called before
/// each window is made. The desktop goes with the program, since a thread that
/// had windows may not leave it.
pub fn leave() Error!void {
    if (on_own_desktop) return;
    var buf: [40:0]u16 = undefined;
    const prefix = std.unicode.utf8ToUtf16LeStringLiteral("riptide-test-");
    @memcpy(buf[0..prefix.len], prefix);
    var digits: [10]u8 = undefined;
    const id = std.mem.print(&digits, "{d}", .{win32.GetCurrentProcessId()}) catch return error.NoOwnDesktop;
    for (id, buf[prefix.len..][0..id.len]) |d, *c| c.* = d;
    buf[prefix.len + id.len] = 0;
    // zigwin32 has no name for no flags; this one only lets other accounts hook it
    const desktop = win32.CreateDesktopW(&buf, null, null, win32.DF_ALLOWOTHERACCOUNTHOOK, win32.GENERIC_ALL, null) orelse return error.NoOwnDesktop;
    if (win32.SetThreadDesktop(desktop) == 0) {
        _ = win32.CloseDesktop(desktop);
        return error.NoOwnDesktop;
    }
    on_own_desktop = true;
}

/// Whether a window of this program is the foreground one. The window that is
/// may be another from one moment to the next, as someone uses the machine.
pub fn has() bool {
    var process: u32 = 0;
    _ = win32.GetWindowThreadProcessId(win32.GetForegroundWindow(), &process);
    return process == win32.GetCurrentProcessId();
}
