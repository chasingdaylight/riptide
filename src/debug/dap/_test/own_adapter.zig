//! RIPTIDE's own debug adapter for the tests, built by `zig build test`:
//! `riptide dap` alone.

const std = @import("std");
const dap_command = @import("dap_command");

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    const argv = try init.minimal.args.toSlice(arena);
    // the first is `dap`
    return dap_command.run(init.gpa, arena, init.io, if (argv.len > 2) argv[2..] else &.{});
}
