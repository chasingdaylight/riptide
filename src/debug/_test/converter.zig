//! The converter the debug-info cache's tests start, built by `zig build
//! test`: `riptide rdi` alone (its arguments are those after `rdi`), a
//! console program that opens no window, reads no input and exits.

const std = @import("std");
const rdi_command = @import("rdi_command");

pub fn main(init: std.process.Init) !u8 {
    const argv = try init.minimal.args.toSlice(init.arena.allocator());
    var buf: [1024]u8 = undefined;
    var err = std.Io.File.stderr().writerStreaming(init.io, &buf);
    defer err.interface.flush() catch {};
    return rdi_command.run(init.gpa, init.io, argv[1..], &err.interface);
}
