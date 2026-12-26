//! What of a frame a session's file keeps (#772; `docs/design.md`,
//! "Reopening as it was left"): the texts not saved, and those of the
//! written forms a reload uses (`saved/`) that mean something in another
//! run, each named here. What runs (`saved/running.zig`) is not among them:
//! its text has the agents' tokens, and is never to be on the disk.

const std = @import("std");
const text = @import("rstd").text;
const designer_view = @import("../designer_view.zig");
const documents = @import("../documents.zig");
const file = @import("file.zig");
const file_tabs = @import("../file_tabs.zig");
const form_files = @import("../../code/files.zig");
const found = @import("../saved/found.zig");
const frame_form = @import("../saved/frame.zig");
const history_mod = @import("../history.zig");
const project_mod = @import("../../project/__root__.zig");
const tabs_form = @import("../saved/tabs.zig");
const trees_form = @import("trees.zig");
const text_view = @import("../text_view.zig");
const ui = @import("../../ui/__root__.zig");
const written = @import("../saved/written.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Part = file.Part;
const panels = ui.panels;

/// The parts' names, which the status bar says too.
const names = struct {
    const files = "files open";
    const panel_tree = "panels";
    const views = "tabs";
    const places = "places";
    const folders = "folders open";
};

/// A file that is open: where its cursors are, and the file as it was read
/// or saved last.
pub const File = struct {
    path: []const u8 = "",
    stamp: ?documents.Stamp = null,
    selections: []const text.Selection = &.{},
    primary: usize = 0,
};
pub const Files = struct { list: []const File = &.{} };

/// Of the frame itself.
pub const Places = struct {
    font_size: f32 = 11,
    last_dpi: f32 = 0,
    focus: frame_form.Focus = .{},
    history: found.Places = .{},
    /// What was searched for in the project's files, without what was found.
    find: found.Find = .{},
};
pub const Folders = struct { list: []const project_mod.Tree.Folder = &.{} };

/// The parts, but for the trees', which `trees.add` writes.
pub const Kept = struct { parts: []const Part, trees: trees_form.Trees };

/// `fr` as the parts of a file, all of it `arena`'s own, so that it can be
/// written while the frame goes on.
pub fn take(arena: Allocator, fr: *Frame) Allocator.Error!Kept {
    var out: std.ArrayList(Part) = .empty;
    var files: std.ArrayList(File) = .empty;
    for (fr.documents.list.items) |d| {
        const path = try trees_form.absolute(fr, arena, d.path);
        if (notSaved(fr, d)) try out.append(arena, .{
            .kind = .text,
            .name = path,
            .bytes = try d.buf.slice(arena, .{ .max = d.buf.len() }),
            .format = d.buf.format,
        });
        try files.append(arena, .{ .path = path, .stamp = d.stamp, .selections = d.buf.selections.items, .primary = d.buf.primary });
    }
    // of tabs not shown since they were opened
    var it = fr.documents.places.iterator();
    while (it.next()) |e| try files.append(arena, .{ .path = try trees_form.absolute(fr, arena, e.key_ptr.*), .selections = e.value_ptr.selections, .primary = e.value_ptr.primary });
    try add(arena, &out, names.files, Files{ .list = files.items });
    try add(arena, &out, names.panel_tree, try treeOf(arena, fr));
    try add(arena, &out, names.views, try viewsOf(arena, fr));
    try add(arena, &out, names.places, try placesOf(arena, fr));
    if (fr.projects.current) |*p| if (fr.projects.named) try add(arena, &out, names.folders, Folders{ .list = try p.tree.folders(arena) });
    return .{ .parts = out.items, .trees = try trees_form.take(arena, fr, trees_form.max_bytes) };
}

fn add(arena: Allocator, out: *std.ArrayList(Part), name: []const u8, value: anytype) Allocator.Error!void {
    try out.append(arena, .{ .name = name, .bytes = try written.write(arena, value) });
}

/// Whether `d` has what its file does not: changes, or for a new form's
/// file, which is not there yet, all of it once one of the form's changed.
fn notSaved(fr: *const Frame, d: *const documents.Document) bool {
    if (d.buf.isModified()) return true;
    if (d.stamp != null) return false;
    const form = fr.designs.ofBuffer(&d.buf) orelse return false;
    return form.design.dirty();
}

fn showsFiles(view: []const u8) bool {
    return std.mem.eql(u8, view, text_view.name) or std.mem.eql(u8, view, designer_view.name);
}

fn treeOf(arena: Allocator, fr: *Frame) Allocator.Error!panels.Saved {
    var tree: panels.Saved = try .take(arena, fr.tree);
    const list = try arena.dupe(panels.Saved.Panel, tree.panels);
    for (list) |*p| {
        const tabs = try arena.dupe(panels.Saved.Tab, p.tabs);
        for (tabs) |*t| if (showsFiles(t.view)) {
            t.expr = try trees_form.absolute(fr, arena, t.expr);
        };
        p.tabs = tabs;
    }
    tree.panels = list;
    return tree;
}

/// The tabs' states but for what is of this run: the output, the results
/// and the debugger's, and the counts of what ran in it.
fn viewsOf(arena: Allocator, fr: *Frame) Allocator.Error!tabs_form.Tabs {
    const all = try tabs_form.take(arena, fr.tree, &fr.panel_frame.states);
    var out: std.ArrayList(tabs_form.Tab) = .empty;
    for (all.list) |t| {
        if (t.log != null or t.tests != null or t.problems != null or t.table != null or t.memory != null or t.disasm != null) continue;
        var kept = t;
        if (kept.editor) |*e| {
            // the text is read again, its version another
            e.version = 0;
            e.lines = 0;
        }
        if (kept.git) |*g| {
            g.selected = null;
            g.messages_done = 0;
            g.branches_made = 0;
        }
        if (kept.properties) |*p| p.menu_at = null;
        if (kept.agent) |*a| a.* = .{ .prompt = a.prompt };
        try out.append(arena, kept);
    }
    return .{ .list = out.items };
}

fn placesOf(arena: Allocator, fr: *Frame) Allocator.Error!Places {
    const history: found.Places = .take(&fr.history);
    const list = try arena.dupe(history_mod.Place, history.list);
    for (list) |*p| p.path = try trees_form.absolute(fr, arena, p.path);
    var focus: frame_form.Focus = .take(fr);
    focus.attention = 0;
    const find: found.Find = .take(&fr.find);
    return .{
        .font_size = fr.font_size,
        .last_dpi = fr.last_dpi,
        .focus = focus,
        .history = .{ .list = list, .index = history.index },
        .find = .{ .needle = find.needle, .replacement = find.replacement, .include = find.include, .exclude = find.exclude, .options = find.options },
    };
}

/// How much of a file is taken.
pub const How = enum {
    /// All, in a new window.
    window,
    /// The files, beside what a window has open that goes over to another
    /// project.
    files,
    /// The texts not saved alone, as the rest did not open twice.
    texts,
};

/// Gives `fr` what `parts` keep; returns what could not be taken, by name,
/// in `arena`. A part that fails leaves the others.
pub fn put(arena: Allocator, fr: *Frame, parts: []const Part, how: How) Allocator.Error![]const []const u8 {
    var lost: std.ArrayList([]const u8) = .empty;
    const files = try read(Files, arena, parts, names.files, &lost) orelse Files{};
    var texts: std.ArrayList([]const u8) = .empty;
    var maker: trees_form.Maker = .{ .arena = arena, .fr = fr, .parts = if (how == .texts) &.{} else parts, .lost = &lost };
    for (parts) |*p| if (p.kind == .text) {
        if (try putText(&maker, p, fileOf(&files, p.name))) try texts.append(arena, p.name) else try lost.append(arena, p.name);
    };
    try texts.appendSlice(arena, try maker.rest());
    if (how != .texts) {
        for (files.list) |*f| if (fr.documents.find(f.path) == null) try fr.documents.addPlace(f.path, f.selections, f.primary);
        const tree = try read(panels.Saved, arena, parts, names.panel_tree, &lost);
        const views = try read(tabs_form.Tabs, arena, parts, names.views, &lost) orelse tabs_form.Tabs{};
        if (tree) |*t| switch (how) {
            .window => if (t.make(fr.tree.gpa)) |made| {
                fr.tree.deinit();
                fr.tree.* = made;
                try tabs_form.make(&views, fr.tree, &fr.panel_frame.states);
            } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.BadSaved => try lost.append(arena, names.panel_tree),
            },
            .files => try putTabs(fr, t, &views),
            .texts => {},
        };
        if (try read(Folders, arena, parts, names.folders, &lost)) |f| if (fr.projects.current) |*p| try p.tree.restore(f.list);
        if (how == .window) if (try read(Places, arena, parts, names.places, &lost)) |*p| try putPlaces(fr, p);
    }
    // a text that no tab shows would not be seen
    for (texts.items) |path| if (!try isShown(fr, arena, path)) try openTab(fr, path);
    // a file that changed meanwhile is read again, or asked about
    fr.documents.stale = true;
    return lost.items;
}

fn fileOf(files: *const Files, path: []const u8) File {
    for (files.list) |f| if (std.mem.eql(u8, f.path, path)) return f;
    return .{ .path = path };
}

/// The part `name`; null where there is none, or, `lost` naming it, where
/// it cannot be read.
fn read(comptime T: type, arena: Allocator, parts: []const Part, name: []const u8, lost: *std.ArrayList([]const u8)) Allocator.Error!?T {
    for (parts) |*p| if (p.kind == .part and std.mem.eql(u8, p.name, name)) {
        return written.read(T, arena, try arena.dupeSentinel(u8, p.bytes, 0)) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Unreadable => {
                try lost.append(arena, name);
                return null;
            },
        };
    };
    return null;
}

/// Opens the text `p` with its undo tree, or without one over its file as it
/// is now; false where the file is
/// open with other changes not saved, which stay.
fn putText(maker: *trees_form.Maker, p: *const Part, f: File) Allocator.Error!bool {
    const fr = maker.fr;
    const docs = &fr.documents;
    const open = docs.find(p.name);
    if (open) |d| if (d.buf.isModified()) return docs.holds(d, p.bytes);
    const with_tree = if (open == null) try maker.text(p.name, p.bytes) else null;
    const d = with_tree orelse try docs.restore(fr.io, p.name, p.bytes);
    d.buf.format = p.format;
    if (f.stamp) |s| d.stamp = s;
    if (f.selections.len != 0) try d.buf.setSelections(f.selections, f.primary);
    return true;
}

fn putPlaces(fr: *Frame, p: *const Places) Allocator.Error!void {
    fr.font_size = std.math.clamp(p.font_size, 6, 72);
    fr.last_dpi = p.last_dpi;
    p.focus.put(fr);
    try p.history.put(&fr.history);
    try p.find.put(&fr.find);
}

/// Opens the tabs of `saved` that show files in the panel files go to, with
/// their states from `views`; those of files shown already are left out.
fn putTabs(fr: *Frame, saved: *const panels.Saved, views: *const tabs_form.Tabs) Allocator.Error!void {
    var focus: ?*panels.Tab = null;
    for (saved.panels) |*p| for (p.tabs) |*t| {
        if (!showsFiles(t.view) or t.expr.len == 0 or hasTab(fr, t.view, t.expr)) continue;
        const tab = try fr.tree.openTab(file_tabs.textPanel(fr), t.view);
        try fr.tree.setTabExpr(tab, t.expr);
        for (t.settings) |s| try fr.tree.setTabSetting(tab, s.name, s.value);
        for (views.list) |v| if (v.id == t.id) {
            var state = v;
            state.id = tab.id;
            try tabs_form.make(&.{ .list = &.{state} }, fr.tree, &fr.panel_frame.states);
        };
        if (t.id == p.selected) focus = tab;
    };
    const t = focus orelse return;
    fr.tree.focusTab(t.panel, t);
    fr.tree.focusPanel(t.panel);
}

fn hasTab(fr: *const Frame, view: []const u8, expr: []const u8) bool {
    var it: ?*panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (std.mem.eql(u8, t.view, view) and std.mem.eql(u8, t.expr, expr)) return true;
    };
    return false;
}

/// Whether a tab shows the file `path`, a designer tab all of its form's.
fn isShown(fr: *const Frame, arena: Allocator, path: []const u8) Allocator.Error!bool {
    var it: ?*panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (!showsFiles(t.view) or t.expr.len == 0) continue;
        if (std.mem.eql(u8, t.expr, path)) return true;
        if (!std.mem.eql(u8, t.view, designer_view.name)) continue;
        const where = form_files.paths(arena, t.expr) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.NotAFormFile => continue,
        };
        for (where.paths) |x| if (std.mem.eql(u8, x, path)) return true;
    };
    return false;
}

/// Shows `path` in a text tab, the tab with the focus keeping it.
fn openTab(fr: *Frame, path: []const u8) Allocator.Error!void {
    const panel = file_tabs.textPanel(fr);
    const before = panel.selected_tab;
    const tab = try fr.tree.openTab(panel, text_view.name);
    try fr.tree.setTabExpr(tab, path);
    if (before) |t| if (t.expr.len != 0) fr.tree.focusTab(panel, t);
}

/// Closes the tabs that show files, and the files and forms: their
/// session's file has them.
pub fn closeFiles(fr: *Frame) void {
    closeFileTabs(fr);
    while (fr.designs.list.items.len != 0) fr.designs.release(fr.designs.list.items[0]);
    while (fr.documents.list.items.len != 0) fr.documents.close(fr.documents.list.items[0]);
    fr.documents.forgetPlaces();
    fr.disk_asked = null;
    fr.link_asked = null;
}

pub fn closeFileTabs(fr: *Frame) void {
    while (fileTab(fr)) |t| fr.tree.closeTab(t);
}

fn fileTab(fr: *const Frame) ?*panels.Tab {
    var it: ?*panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (showsFiles(t.view) and t.expr.len != 0) return t;
    };
    return null;
}
