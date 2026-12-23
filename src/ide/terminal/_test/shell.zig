//! What the tests run on rstd's console server: it says it is ready and what
//! `RIPTIDE_TERM_TEST` is, repeats a line it reads
//! and ends with 3.
const std = @import("std");
const win32 = @import("rstd").win32;

const console = win32.system.console;
const kernel32 = win32.kernel32;
const L = std.unicode.utf8ToUtf16LeStringLiteral;

fn say(text: []const u8) void {
    var n: u32 = 0;
    _ = kernel32.WriteFile(kernel32.GetStdHandle(console.STD_OUTPUT_HANDLE), text.ptr, @intCast(text.len), &n, null);
}

pub fn main() void {
    var wide: [32:0]u16 = undefined;
    var value: [32]u8 = undefined;
    const len = kernel32.GetEnvironmentVariableW(L("RIPTIDE_TERM_TEST"), @ptrCast(&wide), wide.len);
    const n = std.unicode.wtf16LeToWtf8(&value, wide[0..@min(len, 8)]);
    say("ready ");
    say(value[0..n]);
    say("\r\n");
    var line: [64]u8 = undefined;
    var got: u32 = 0;
    _ = kernel32.ReadFile(kernel32.GetStdHandle(console.STD_INPUT_HANDLE), &line, line.len, &got, null);
    say("got-");
    say(std.mem.trimEnd(u8, line[0..got], "\r\n"));
    kernel32.ExitProcess(3);
}
