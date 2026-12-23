//! New Project (#294): `zig init`, or `zig init --minimal`, run in a
//! folder, made if it is not there, by the Zig of the project open, as
//! VibeFPMGUI's New Project runs its package manager's `new`; what it
//! writes is shown in the Output view, and the folder is then opened as
//! the project. `zig init` keeps the files the folder already has.

const std = @import("std");
const file_tabs = @import("file_tabs.zig");
const project_commands = @import("project_commands.zig");
const ui = @import("../ui/__root__.zig");
const project_mod = @import("../project/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Process = project_mod.Process;
const Regs = ui.commands.Regs;
const Settings = project_mod.Settings;
const Spec = ui.commands.Spec;

pub const Kind = enum { new_project, new_minimal_project };

pub const specs = [_]Spec{
    .{ .name = "new_project", .display_name = "New Project", .icon = .add, .description = "Runs zig init in a folder, made if it is not there, and opens it as the project.", .search_tags = "project,create,init,zig,folder" },
    .{ .name = "new_minimal_project", .display_name = "New Minimal Project", .icon = .add, .description = "Runs zig init --minimal in a folder, made if it is not there, and opens it as the project.", .search_tags = "project,create,init,zig,folder,minimal" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// A run of `zig init`, while it goes on.
pub const Run = struct {
    process: ?*Process = null,
    /// The folder, and what the run wrote, in `gpa`.
    folder: []u8 = "",
    output: std.ArrayList(u8) = .empty,

    pub fn deinit(self: *Run, gpa: Allocator) void {
        if (self.process) |p| p.finish();
        gpa.free(self.folder);
        self.output.deinit(gpa);
    }
};

/// Runs `kind` with `regs`: a folder in the string starts `zig init` there;
/// none opens the query row that asks for it.
pub fn run(fr: *Frame, kind: Kind, regs: Regs, arena: Allocator) Allocator.Error!void {
    if (regs.string.len == 0) return file_tabs.openQuery(fr, regs.tab, switch (kind) {
        .new_project => .new_project,
        .new_minimal_project => .new_minimal_project,
    });
    const io = fr.io orelse return;
    const gpa = fr.panel_frame.gpa;
    if (fr.new_project.process != null) return fr.setStatus("zig init runs already");
    Io.Dir.cwd().createDirPath(io, regs.string) catch return fr.setStatus("No project made: the folder could not be made");
    // the Zig of the project open, which the new one keeps
    const zig = if (fr.projects.current) |*p| p.settings.zig else "";
    if (zig.len != 0) try keepZig(gpa, arena, io, regs.string, zig);
    const argv: []const []const u8 = switch (kind) {
        .new_project => &.{ if (zig.len == 0) "zig" else zig, "init" },
        .new_minimal_project => &.{ if (zig.len == 0) "zig" else zig, "init", "--minimal" },
    };
    var options = fr.projects.process_options;
    options.cwd = regs.string;
    const folder = try gpa.dupe(u8, regs.string);
    errdefer gpa.free(folder);
    const process = Process.start(gpa, io, argv, options) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return fr.setStatus("No project made: no thread could be started for zig init"),
    };
    fr.new_project.deinit(gpa);
    fr.new_project = .{ .process = process, .folder = folder };
    fr.setStatus("Making the project");
}

/// Writes a settings file naming `zig` into `folder` when it has none.
fn keepZig(gpa: Allocator, arena: Allocator, io: Io, folder: []const u8, zig: []const u8) Allocator.Error!void {
    const path = try Io.Dir.path.join(arena, &.{ folder, Settings.file_name });
    if (Io.Dir.cwd().access(io, path, .{})) |_| return else |_| {}
    var s: Settings = .init(gpa);
    defer s.deinit();
    s.zig = try gpa.dupe(u8, zig);
    const text = try s.write(arena);
    Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = text }) catch {};
}

/// Takes what `zig init` wrote; when it ends, shows it in the Output view
/// and opens the folder, or says why not.
pub fn poll(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const r = &fr.new_project;
    const p = r.process orelse return;
    const gpa = fr.panel_frame.gpa;
    const end = try p.take(gpa, &r.output) orelse return;
    p.finish();
    r.process = null;
    try fr.output.note(try arena.print("zig init in {s}:\n{s}", .{ r.folder, r.output.items }));
    r.output.clearRetainingCapacity();
    switch (end) {
        .exited => |code| if (code == 0) return project_commands.openProject(fr, r.folder) else fr.setStatus(try arena.print("zig init failed with exit code {d}; its output is in the Output view", .{code})),
        .killed, .stopped => fr.setStatus("zig init was stopped"),
        .failed => |err| fr.setStatus(try arena.print("zig init could not be started ({t}); set \"zig\" in {s}", .{ err, Settings.file_name })),
    }
}
