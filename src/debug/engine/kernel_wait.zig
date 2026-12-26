//! Whether a stopped thread is in a call to Windows' kernel, which puts
//! registers back as it returns: those a function returns its value and is
//! given its parameters in are not kept from a debugger's write then.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const Ctrl = @import("Ctrl.zig");

const Arch = rstd.arch.Arch;

/// Whether the thread of `process` with its instruction pointer at `ip`
/// is, or has just been, in one.
pub fn isIn(c: *Ctrl, process: types.Handle, arch: Arch, ip: u64) bool {
    // what comes before it and is at it, in a system DLL's function
    var code: [10]u8 = undefined;
    if (ip < 8 or c.read(process, ip - 8, &code) != code.len) return false;
    return isAfter(arch, code[0..8], code[8]);
}

fn isAfter(arch: Arch, before: *const [8]u8, next: u8) bool {
    // `syscall`, or the interrupt it has beside it
    if (arch == .x64) return std.mem.eql(u8, before[6..], &.{ 0x0F, 0x05 }) or std.mem.eql(u8, before[6..], &.{ 0xCD, 0x2E });
    if (arch != .x86 or (next != 0xC2 and next != 0xC3)) return false;
    // `call edx`, or `call fs:[0C0h]`, into the 64-bit side
    return std.mem.eql(u8, before[6..], &.{ 0xFF, 0xD2 }) or std.mem.eql(u8, before[1..], &.{ 0x64, 0xFF, 0x15, 0xC0, 0, 0, 0 });
}

test "a thread in a call to the kernel is after its instruction" {
    try std.testing.expect(isAfter(.x64, &.{ 0, 0, 0, 0, 0, 0, 0x0F, 0x05 }, 0xC3));
    try std.testing.expect(!isAfter(.x64, &.{ 0, 0, 0, 0, 0, 0, 0x89, 0xC8 }, 0xC3));
    try std.testing.expect(isAfter(.x86, &.{ 0xBA, 0, 0, 0, 0, 0, 0xFF, 0xD2 }, 0xC2));
    try std.testing.expect(isAfter(.x86, &.{ 0, 0x64, 0xFF, 0x15, 0xC0, 0, 0, 0 }, 0xC3));
    // any other call through `edx`
    try std.testing.expect(!isAfter(.x86, &.{ 0, 0, 0, 0, 0, 0, 0xFF, 0xD2 }, 0x89));
}
