//! The debugger: `riptide rdi` and the engine's layers, ported from the
//! RAD Debugger; nothing here is about the interface (#231).

pub const dap = @import("dap/__root__.zig");
pub const disasm = @import("disasm/__root__.zig");
pub const engine = @import("engine/__root__.zig");
pub const info = @import("info/__root__.zig");
pub const namer = @import("namer.zig");
pub const rdi_command = @import("rdi_command.zig");

test {
    _ = dap;
    _ = disasm;
    _ = engine;
    _ = info;
    _ = @import("_test/rdi_command.zig");
}
