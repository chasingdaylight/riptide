//! Show Compile Command (#295): the command `compile_commands.json` gives
//! the file of the text tab, with the folder it runs in, written in the
//! Output view, as VibeFPMGUI's Show Compile Command shows it; the status
//! bar says when the project has no database or it has no entry for the
//! file.

const std = @import("std");
const beside_terminal = @import("beside_terminal.zig");
const project_mod = @import("../project/__root__.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const CompileCommands = project_mod.CompileCommands;
const Id = ui.panels.Panel.Id;

/// Shows the command of the file of the text tab `tab`.
pub fn show(fr: *Frame, tab: Id, arena: Allocator) Allocator.Error!void {
    const io = fr.io orelse return;
    const t = fr.textTab(tab) orelse return fr.setStatus("No file is shown: open a C file first");
    const name = std.Io.Dir.path.basename(t.expr);
    const p = try fr.projects.get(io);
    const db = &(p.compile_commands orelse return fr.setStatus(try arena.print("The project has no {s}", .{CompileCommands.file_name})));
    const e = try db.find(arena, try fr.projects.absolute(arena, io, t.expr)) orelse
        return fr.setStatus(try arena.print("{s} has no entry for {s}", .{ CompileCommands.file_name, name }));
    try fr.output.note(try arena.print("The compile command of {s}, in {s}:\n{s}\n", .{ e.file, e.directory, try CompileCommands.join(arena, e.args) }));
    try beside_terminal.showOutput(fr);
    fr.setStatus(try arena.print("The compile command of {s} is in the Output view", .{name}));
}
