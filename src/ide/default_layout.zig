//! The panels `riptide ui` starts with: those of the RAD Debugger's default
//! layout, holding RIPTIDE's views. A column of 70 percent on the left for
//! the code; on the right, a quarter, a half and a quarter, for the files,
//! the watch and output, and the symbols.
//!
//! After the default layout of `ResetToDefaultPanels` in `rd_frame`
//! (`src/raddbg/raddbg_core.c`), commit d33d0a49 of EpicGames/raddebugger;
//! MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const panels = @import("../ui/__root__.zig").panels;

const Allocator = std.mem.Allocator;

pub fn build(gpa: Allocator) Allocator.Error!panels.Tree {
    var tree: panels.Tree = try .init(gpa, .x);
    errdefer tree.deinit();
    const code = tree.root;
    const files = try tree.split(code, .right);
    const watch = try tree.split(files, .down);
    const symbols = try tree.split(watch, .down);
    code.pct_of_parent = 0.7;
    if (code.next) |right| right.pct_of_parent = 0.3;
    files.pct_of_parent = 0.25;
    watch.pct_of_parent = 0.5;
    symbols.pct_of_parent = 0.25;

    const hello_zig = try tree.openTab(code, "hello_zig");
    _ = try tree.openTab(code, "hello_c");
    tree.focusTab(code, hello_zig);
    _ = try tree.openTab(files, "files");
    const w = try tree.openTab(watch, "watch");
    _ = try tree.openTab(watch, "output");
    tree.focusTab(watch, w);
    _ = try tree.openTab(symbols, "symbols");
    tree.focusPanel(code);
    return tree;
}
