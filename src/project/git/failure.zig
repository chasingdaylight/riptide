//! What git's output says went wrong, in one line, for the status bar: the
//! first line is often not it (`To ADDRESS` before a push's rejection, a
//! `hint:`), and a merge that stops at conflicts says so on standard output.

const std = @import("std");

/// The line of `errors` (standard error) or `output` that says why git
/// failed; empty when neither has one.
pub fn line(errors: []const u8, output: []const u8) []const u8 {
    if (find(errors, "! [")) |l| return l;
    if (find(output, "Automatic merge failed")) |l| return l;
    if (find(output, "CONFLICT ")) |l| return l;
    return first(errors) orelse first(output) orelse "";
}

/// The first line that begins with `start`, blanks before it left out.
fn find(text: []const u8, start: []const u8) ?[]const u8 {
    var it = std.mem.tokenizeAny(u8, text, "\r\n");
    while (it.next()) |raw| {
        const l = std.mem.trim(u8, raw, " \t");
        if (std.mem.startsWith(u8, l, start)) return l;
    }
    return null;
}

/// Lines that say no reason: addresses, advice, and git's prompt for a
/// name or a password finding no terminal, before what it was for.
const passed_over = [_][]const u8{ "To ", "From ", "hint:", "warning:", "bash: ", "error: failed to execute prompt script" };

fn first(text: []const u8) ?[]const u8 {
    var it = std.mem.tokenizeAny(u8, text, "\r\n");
    next: while (it.next()) |raw| {
        const l = std.mem.trim(u8, raw, " \t");
        if (l.len == 0 or std.mem.eql(u8, l, "remote:")) continue;
        for (passed_over) |p| if (std.mem.startsWith(u8, l, p)) continue :next;
        return l;
    }
    return null;
}
