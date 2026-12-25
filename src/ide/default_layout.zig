//! The panels `riptide ui` starts with when the user has no layout saved:
//! those of the RAD Debugger's default layout, holding RIPTIDE's
//! views, as config text. A column of 70 percent on the left for the code,
//! where files open; on the right, a quarter, a half and a quarter, for
//! the files and the toolbox, the properties, watch, locals, the call stack
//! and the registers, and the symbols: the toolbox and the properties where
//! the reference keeps its lists and its watch tables. Below them, across
//! the window, the views that report a result (`output_views.zig`), where
//! terminals open too (`terminal_panel.zig`; emanspeaks, #777, #792).
//!
//! After the default layout of `ResetToDefaultPanels` in `rd_frame`
//! (`src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const panels = @import("../ui/__root__.zig").panels;

const Allocator = std.mem.Allocator;

pub const text =
    \\window: panels:
    \\{
    \\  0.70:
    \\  {
    \\    0.70: selected
    \\    0.30:
    \\    {
    \\      0.25:
    \\      {
    \\        files: selected
    \\        toolbox
    \\      }
    \\      0.50:
    \\      {
    \\        properties: selected
    \\        watch
    \\        locals
    \\        call_stack
    \\        registers
    \\      }
    \\      0.25: symbols: selected
    \\    }
    \\  }
    \\  0.30:
    \\  {
    \\    output: selected
    \\    problems
    \\    tests
    \\    find_results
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
