//! What the tests run on rstd's console server: it says it is ready and what
//! `RIPTIDE_TERM_TEST` is, repeats a line it reads
//! and ends with 3; or, told `records`, writes each key record it reads
//! until Escape is pressed.
const std = @import("std");
const win32 = @import("rstd").win32;

const console = win32.system.console;
const kernel32 = win32.kernel32;
const L = std.unicode.utf8ToUtf16LeStringLiteral;

fn say(text: []const u8) void {
    var n: u32 = 0;
    _ = kernel32.WriteFile(kernel32.GetStdHandle(console.STD_OUTPUT_HANDLE), text.ptr, @intCast(text.len), &n, null);
}

fn records() void {
    const in = kernel32.GetStdHandle(console.STD_INPUT_HANDLE);
    while (true) {
        var r: [1]console.INPUT_RECORD = undefined;
        var got: u32 = 0;
        if (kernel32.ReadConsoleInputW(in, &r, 1, &got) == 0) break;
        if (got == 0 or r[0].EventType != console.KEY_EVENT) continue;
        const k = r[0].Event.KeyEvent;
        var buf: [64]u8 = undefined;
        say(std.fmt.bufPrint(&buf, "{d} {d} {d} {d} {d}.\r\n", .{ k.wVirtualKeyCode, k.wVirtualScanCode, k.uChar.UnicodeChar, k.bKeyDown, k.dwControlKeyState }) catch unreachable);
        if (k.wVirtualKeyCode == 0x1b) break;
    }
    kernel32.ExitProcess(3);
}

pub fn main() void {
    var wide: [32:0]u16 = undefined;
    var value: [32]u8 = undefined;
    const len = kernel32.GetEnvironmentVariableW(L("RIPTIDE_TERM_TEST"), @ptrCast(&wide), wide.len);
    const n = std.unicode.wtf16LeToWtf8(&value, wide[0..@min(len, 8)]);
    say("ready ");
    say(value[0..n]);
    say("\r\n");
    if (std.mem.eql(u8, value[0..n], "records")) return records();
    var line: [64]u8 = undefined;
    var got: u32 = 0;
    _ = kernel32.ReadFile(kernel32.GetStdHandle(console.STD_INPUT_HANDLE), &line, line.len, &got, null);
    say("got-");
    say(std.mem.trimEnd(u8, line[0..got], "\r\n"));
    kernel32.ExitProcess(3);
}
