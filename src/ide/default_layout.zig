//! The panels `riptide ui` starts with when the user has no layout saved:
//! those of the RAD Debugger's default layout, holding RIPTIDE's
//! views, as config text. A column of 70 percent on the left for the code;
//! on the right, a quarter, a half and a quarter, for the files, the watch
//! and output, and the symbols.
//!
//! After the default layout of `ResetToDefaultPanels` in `rd_frame`
//! (`src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const panels = @import("../ui/__root__.zig").panels;

const Allocator = std.mem.Allocator;

pub const text =
    \\window: split_x panels:
    \\{
    \\  0.70:
    \\  {
    \\    hello_zig: selected
    \\    hello_c
    \\    selected
    \\  }
    \\  0.30:
    \\  {
    \\    0.25: files: selected
    \\    0.50:
    \\    {
    \\      watch: selected
    \\      output
    \\    }
    \\    0.25: symbols: selected
    \\  }
    \\}
    \\
;

/// The default layout's tree. Panics if `text` has no panels, a broken
/// invariant.
pub fn build(gpa: Allocator) Allocator.Error!panels.Tree {
    return panels.config.read(gpa, text) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.NoPanels => std.debug.panic("the default layout has no panels", .{}),
    };
}
