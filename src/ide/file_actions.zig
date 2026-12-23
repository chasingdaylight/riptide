//! The Files view's commands, on its selected row: filtering the rows by
//! name, showing or leaving out the hidden and ignored entries, opening a
//! file with the program Windows has for it, showing it in Explorer,
//! copying its path, renaming it, deleting it to the recycle bin, and a
//! new file or folder beside it; listed in the view's context menu.

const std = @import("std");
const designer_view = @import("designer_view.zig");
const files_view = @import("files_view.zig");
const query_bar = @import("query_bar.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Regs = ui.commands.Regs;
const Spec = ui.commands.Spec;
const Tab = ui.panels.Tab;
const path = Io.Dir.path;

pub const Kind = enum { filter_files, toggle_ignored_files, open_with_default, show_in_explorer, copy_path, rename_file, delete_file, new_file, new_folder };

pub const specs = [_]Spec{
    .{ .name = "filter_files", .display_name = "Filter Files", .description = "Shows the files whose names match what is typed, and the folders on their way.", .search_tags = "filter,find,files" },
    .{ .name = "toggle_ignored_files", .display_name = "Show Hidden and Ignored Files", .description = "Shows the files a .gitignore names, and those whose names begin with a dot, grayed; or leaves them out.", .search_tags = "gitignore,hidden,ignored,files" },
    .{ .name = "open_with_default", .display_name = "Open With Default Program", .description = "Opens the file with the program Windows has for its kind.", .search_tags = "open,shell,program,files" },
    .{ .name = "show_in_explorer", .display_name = "Show in Explorer", .icon = .folder_closed_filled, .description = "Opens the file's folder in Explorer, with the file selected.", .search_tags = "explorer,reveal,folder,files" },
    .{ .name = "copy_path", .display_name = "Copy Path", .icon = .clipboard, .description = "Copies the file's full path.", .search_tags = "copy,path,clipboard,files" },
    .{ .name = "rename_file", .display_name = "Rename File", .description = "Renames the file or folder.", .search_tags = "rename,move,files" },
    .{ .name = "delete_file", .display_name = "Delete File", .icon = .trash, .description = "Moves the file or folder to the recycle bin.", .search_tags = "delete,remove,recycle,trash,files" },
    .{ .name = "new_file", .display_name = "New File", .icon = .add, .description = "Makes an empty file in the selected folder, or beside the selected file, and opens it.", .search_tags = "new,create,file,files" },
    .{ .name = "new_folder", .display_name = "New Folder", .icon = .add, .description = "Makes a folder in the selected folder, or beside the selected file.", .search_tags = "new,create,folder,directory,files" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The context menu's commands, and their letters.
pub const menu = [_][]const u8{ "open_with_default", "show_in_explorer", "copy_path", "", "rename_file", "delete_file", "", "new_file", "new_folder", "", "filter_files", "toggle_ignored_files" };
pub const menu_codepoints = [_]u21{ 'o', 'e', 'p', 0, 'r', 'd', 0, 'n', 'f', 0, 'i', 'h' };

comptime {
    std.debug.assert(menu.len == menu_codepoints.len);
}

pub const ShellError = error{ InvalidUtf8, OutOfMemory, Failed };

/// What the shell does with a file, given by the window, since it is the
/// platform's (`rstd.windows.shell`); absolute paths.
pub const Shell = struct {
    recycle: *const fn (gpa: Allocator, file: []const u8) ShellError!void,
    open: *const fn (gpa: Allocator, file: []const u8) ShellError!void,
    reveal: *const fn (gpa: Allocator, file: []const u8) ShellError!void,
};

/// The Files tab `id` names, or the first in the panels.
pub fn filesTab(fr: *Frame, id: u64) ?*Tab {
    if (fr.tree.tabFromId(id)) |t| if (std.mem.eql(u8, t.view, files_view.name)) return t;
    var it: ?*ui.panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (std.mem.eql(u8, t.view, files_view.name)) return t;
    };
    return null;
}

/// Runs `kind` with `regs`, in the Files tab they name or the first.
pub fn run(fr: *Frame, kind: Kind, regs: Regs, arena: Allocator) Allocator.Error!void {
    const io = fr.io orelse return;
    const tab = filesTab(fr, regs.tab) orelse return fr.setStatus("No Files view is open");
    const st = try fr.panel_frame.states.get(files_view.TabState, tab.id);
    switch (kind) {
        .filter_files => return st.query.begin(.filter, st.filter()),
        .toggle_ignored_files => {
            st.show_ignored = !st.show_ignored;
            return;
        },
        .new_file, .new_folder => {
            if (regs.string.len == 0) return st.query.begin(if (kind == .new_file) .new_file else .new_folder, "");
            return make(fr, arena, io, try folderOf(fr, arena, io, st), regs.string, kind == .new_folder);
        },
        else => {},
    }
    const row = try files_view.selected(fr, arena, io, st) orelse return fr.setStatus("No file is selected in the Files view");
    const abs = try fr.projects.absolute(arena, io, row.path);
    switch (kind) {
        .copy_path => fr.copy_text = abs,
        .open_with_default, .show_in_explorer => {
            const sh = fr.shell orelse return fr.setStatus("The shell cannot be reached here");
            const f = if (kind == .open_with_default) sh.open else sh.reveal;
            f(arena, abs) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.InvalidUtf8, error.Failed => fr.setStatus(try arena.print("Windows could not open {s}", .{path.basename(abs)})),
            };
        },
        .rename_file => {
            if (regs.string.len == 0) return st.query.begin(.rename_file, row.node.name);
            if (try openUnder(fr, arena, io, abs)) |shown| return fr.setStatus(try arena.print("Close {s} first: its file is renamed", .{path.basename(shown)}));
            const to = try path.join(arena, &.{ path.dirname(abs) orelse "", regs.string });
            Io.Dir.cwd().rename(abs, Io.Dir.cwd(), to, io) catch return fr.setStatus(try arena.print("{s} could not be renamed", .{row.node.name}));
            (try fr.projects.get(io)).markStale();
        },
        .delete_file => {
            if (try openUnder(fr, arena, io, abs)) |shown| return fr.setStatus(try arena.print("Close {s} first: its file is deleted", .{path.basename(shown)}));
            const sh = fr.shell orelse return fr.setStatus("The recycle bin cannot be reached here");
            sh.recycle(arena, abs) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.InvalidUtf8, error.Failed => return fr.setStatus(try arena.print("{s} could not be deleted", .{row.node.name})),
            };
            (try fr.projects.get(io)).markStale();
            fr.setStatus(try arena.print("{s} is in the recycle bin", .{row.node.name}));
        },
        .filter_files, .toggle_ignored_files, .new_file, .new_folder => {},
    }
}

/// The folder new entries go in: the selected folder, the selected file's,
/// or the project's.
fn folderOf(fr: *Frame, arena: Allocator, io: Io, st: *files_view.TabState) Allocator.Error![]const u8 {
    const project = try fr.projects.get(io);
    const row = try files_view.selected(fr, arena, io, st) orelse return project.tree.root_path;
    if (row.node.is_dir) return row.path;
    return path.dirname(row.path) orelse project.tree.root_path;
}

/// Makes the file or folder `name` in `dir`; a file is opened.
fn make(fr: *Frame, arena: Allocator, io: Io, dir: []const u8, name: []const u8, folder: bool) Allocator.Error!void {
    const p = try path.join(arena, &.{ dir, name });
    if (folder) {
        Io.Dir.cwd().createDir(io, p, .default_dir) catch return fr.setStatus(try arena.print("{s} could not be made", .{name}));
    } else {
        const f = Io.Dir.cwd().createFile(io, p, .{ .exclusive = true }) catch return fr.setStatus(try arena.print("{s} could not be made", .{name}));
        f.close(io);
        try fr.queue.push("open", .{ .string = p });
    }
    (try fr.projects.get(io)).markStale();
}

/// The path of a tab that shows `abs` or a file under it, if one does.
fn openUnder(fr: *Frame, arena: Allocator, io: Io, abs: []const u8) Allocator.Error!?[]const u8 {
    var it: ?*ui.panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (t.expr.len == 0 or !(std.mem.eql(u8, t.view, text_view.name) or std.mem.eql(u8, t.view, designer_view.name))) continue;
        const shown = try fr.projects.absolute(arena, io, t.expr);
        if (!std.mem.startsWith(u8, shown, abs)) continue;
        if (shown.len == abs.len or shown[abs.len] == '\\' or shown[abs.len] == '/') return shown;
    };
    return null;
}
