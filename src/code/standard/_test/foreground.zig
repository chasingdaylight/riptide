//! Whether a window of this program is the foreground one. The window that is
//! may be another from one moment to the next, as someone uses the machine.

const win32 = @import("rstd").win32.everything;

pub fn has() bool {
    var process: u32 = 0;
    _ = win32.GetWindowThreadProcessId(win32.GetForegroundWindow(), &process);
    return process == win32.GetCurrentProcessId();
}
