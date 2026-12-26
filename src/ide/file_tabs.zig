//! The tabs that show files: a form's in a designer tab, any other in a
//! text tab, one tab for each file; the query that opens one; and the
//! switch between a form's text and its designer; new forms, and forms
//! saved to other files.

const std = @import("std");
const designer_view = @import("designer_view.zig");
const form_files = @import("../code/files.zig");
const crash_dump = @import("debugger/crash_dump.zig");
const designs = @import("designs.zig");
const form_resources = @import("form_resources.zig");
const query_bar = @import("query_bar.zig");
const shown = @import("shown.zig");
const terminal_panel = @import("terminal_panel.zig");
const text_view = @import("text_view.zig");
const Design = @import("../designer/Design.zig");
const Steps = @import("../designer/Steps.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const panels = ui.panels;

/// Opens the query `kind` for a path in the text tab `id`, or in a new
/// text tab that shows no file, starting at the project's folder.
pub fn openQuery(fr: *Frame, id: panels.Panel.Id, kind: query_bar.Kind) Allocator.Error!void {
    const tab = fr.textTab(id) orelse t: {
        const panel = textPanel(fr);
        const t = try fr.tree.openTab(panel, text_view.name);
        fr.tree.focusPanel(panel);
        break :t t;
    };
    const q = &(try fr.panel_frame.states.get(text_view.TabState, tab.id)).query;
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    q.begin(kind, if (kind.startsInFolder()) folder(fr, &buf) else "");
}

/// Shows the file `path`, a form's in a designer tab and any other in a
/// text tab: the tab that shows it if one does, in either view, the
/// focused tab of its view if that shows no file, or a new one in the
/// panel that last showed a file, or the largest. A form's file that gave
/// no form is read again. A crash dump is opened in the debugger.
pub fn openFile(fr: *Frame, named: []const u8) Allocator.Error!void {
    if (named.len == 0) return;
    var arena: std.heap.ArenaAllocator = .init(fr.documents.gpa);
    defer arena.deinit();
    // whole, as a session kept names it, for one file not to be open twice
    const path = if (fr.session.folder == null) named else if (fr.io) |io| try fr.projects.absolute(arena.allocator(), io, named) else named;
    if (crash_dump.isDumpFile(path)) return fr.queue.push("open_crash_dump", .{ .string = path });
    const is_form = form_files.isFormFile(path);
    if (is_form) if (fr.designs.find(path)) |e| fr.designs.retry(e);
    var it: ?*panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (showsFile(fr, t, path)) {
            fr.tree.focusTab(p, t);
            fr.tree.focusPanel(p);
            return;
        }
    };
    const view = if (is_form) designer_view.name else text_view.name;
    if (fr.tree.focused.selected_tab) |t| if (std.mem.eql(u8, t.view, view) and t.expr.len == 0) {
        try fr.tree.setTabExpr(t, path);
        return;
    };
    const panel = textPanel(fr);
    const tab = try fr.tree.openTab(panel, view);
    try fr.tree.setTabExpr(tab, path);
    fr.tree.focusPanel(panel);
}

/// Whether the text or designer tab `t` shows the file `path`, the
/// designer by any of its form's files.
fn showsFile(fr: *Frame, t: *const panels.Tab, path: []const u8) bool {
    if (t.expr.len == 0) return false;
    const text = std.mem.eql(u8, t.view, text_view.name);
    if (!text and !std.mem.eql(u8, t.view, designer_view.name)) return false;
    if (std.mem.eql(u8, t.expr, path)) return true;
    const entry = fr.designs.find(t.expr) orelse return false;
    return entry.hasFile(path);
}

/// The panel a new text or designer tab goes to: the one that last showed
/// a file, or the largest but for the bottom's (`terminal_panel.isTools`),
/// which is larger than each half of the default layout's code panel.
pub fn textPanel(fr: *Frame) *panels.Panel {
    var largest: *panels.Panel = fr.tree.root.firstLeaf();
    var largest_share: f32 = 0;
    var text_panel: ?*panels.Panel = null;
    var it: ?*panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) {
        if (!p.isLeaf()) continue;
        for (p.tabs.items) |t| if (std.mem.eql(u8, t.view, text_view.name) or std.mem.eql(u8, t.view, designer_view.name)) {
            if (text_panel == null or p.id == fr.last_text_panel) text_panel = p;
        };
        var share: f32 = 1;
        var q: ?*panels.Panel = p;
        while (q) |n| : (q = n.parent) share *= n.pct_of_parent;
        if (share > largest_share and !terminal_panel.isTools(fr.tree, p)) {
            largest = p;
            largest_share = share;
        }
    }
    return text_panel orelse largest;
}

/// Shows the form of the designer tab `id` as text (`.code`), or the form's
/// file of the text tab `id` in the designer, in the same tab, changes not
/// saved and all, since both views edit the same buffers (#146); when the
/// file gives no form, the status bar says why.
pub fn switchView(fr: *Frame, id: panels.Panel.Id, to: enum { code, designer }) Allocator.Error!void {
    const t = fr.tree.tabFromId(id) orelse return;
    if (t.expr.len == 0) return;
    switch (to) {
        .code => {
            if (!std.mem.eql(u8, t.view, designer_view.name)) return;
            if (fr.designs.find(t.expr)) |e| if (e.design()) |d| if (d.busy) return;
            try fr.tree.setTabView(t, text_view.name);
        },
        .designer => {
            if (fr.textTab(id) == null or !form_files.isFormFile(t.expr)) return;
            const io = fr.io orelse return;
            if (fr.designs.find(t.expr)) |e| fr.designs.retry(e);
            const e = try fr.designs.open(io, t.expr);
            if (e.design() == null) return switch (e.opened) {
                .failed => |why| fr.setStatus(why),
                .design => {},
            };
            try fr.tree.setTabView(t, designer_view.name);
        },
    }
}

/// Opens the query for a new form's file in a new designer tab, starting at
/// the Files view's folder with the ending of the project's form language
/// after the cursor; given `path`, shows a new form whose file that is,
/// unless it is no form's file or its files exist. A name with no ending
/// gets the project's.
pub fn newForm(fr: *Frame, path: []const u8, arena: Allocator) Allocator.Error!void {
    if (path.len != 0) {
        const named = if (std.Io.Dir.path.extension(path).len == 0) try arena.print("{s}{s}", .{ path, formEnding(fr) }) else path;
        if (!form_files.isFormFile(named)) return fr.setStatus(try arena.print("{s} is no name of a form's file: " ++ Design.form_files ++ ".", .{path}));
        if (try existing(fr, arena, named)) |p| return fr.setStatus(try arena.print("{s} exists: open it, or give the new form another name.", .{p}));
        return openFile(fr, named);
    }
    const panel = textPanel(fr);
    const tab = try fr.tree.openTab(panel, designer_view.name);
    fr.tree.focusPanel(panel);
    const q = &(try fr.panel_frame.states.get(designer_view.TabState, tab.id)).query;
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir = folder(fr, &buf);
    var start: [std.Io.Dir.max_path_bytes + 16]u8 = undefined;
    q.begin(.new_form, std.mem.print(&start, "{s}{s}", .{ dir, formEnding(fr) }) catch dir);
    // the name goes before the ending
    q.edit.cursor = @min(dir.len, q.edit.len);
    q.edit.mark = q.edit.cursor;
}

/// The ending of a new form's file in the project's form language.
fn formEnding(fr: *const Frame) []const u8 {
    const p = fr.projects.current orelse return ".form.zig";
    return switch (p.settings.form_language) {
        .zig => ".form.zig",
        .c => ".form.c",
    };
}

/// Opens the query for the files to save the form of the designer tab `t`
/// to, starting with its file; given `path`, makes that the form's file
/// and saves it there, unless its files exist. The tab shows it by `path`.
pub fn saveAs(fr: *Frame, t: *panels.Tab, path: []const u8, arena: Allocator) Allocator.Error!void {
    const e = fr.designs.find(t.expr) orelse return;
    const d = e.design() orelse return;
    const io = fr.io orelse return;
    if (d.busy) return;
    if (path.len == 0) {
        fr.tree.focusTab(t.panel, t);
        fr.tree.focusPanel(t.panel);
        const q = &(try fr.panel_frame.states.get(designer_view.TabState, t.id)).query;
        return q.begin(.save_as, d.sourcePath());
    }
    if (!d.hasFile(path)) {
        if (try existing(fr, arena, path)) |p| return fr.setStatus(try arena.print("{s} exists: give the form another name.", .{p}));
        try moveForm(fr, e, d, path, arena);
        try fr.tree.setTabExpr(t, path);
    }
    if (try form_resources.save(fr, d, io, arena)) |why| fr.setStatus(why);
}

/// Moves the form of `e` to the files of `path`: new documents with its
/// text written anew, which it is tied to, its history starting there; the
/// old files' documents give up the form's changes not saved unless a tab
/// shows them.
fn moveForm(fr: *Frame, e: *designs.Entry, d: *Design, path: []const u8, arena: Allocator) Allocator.Error!void {
    const old = d.where;
    const texts = switch (try d.moveTo(path, arena)) {
        .why => |why| return fr.setStatus(why),
        .texts => |t| t,
    };
    const where = d.where orelse return;
    var buffers: Steps.Buffers = .{ null, null };
    for (where.paths, texts, &buffers) |p, text, *buf| {
        if (p.len == 0) continue;
        if (fr.documents.find(p)) |doc| fr.documents.close(doc);
        const own = try fr.documents.gpa.dupe(u8, text);
        const doc = fr.documents.adopt(p, own) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // UTF-8 the writer wrote
            else => std.debug.panic("a form written anew is not a text: {t}", .{err}),
        };
        buf.* = &doc.buf;
    }
    if (try d.tie(buffers)) |why| return fr.setStatus(why);
    try fr.designs.rename(e, path);
    if (old) |w| for (w.paths) |p| if (p.len != 0) if (fr.documents.find(p)) |doc| {
        if (shown.textTabs(fr, doc) == 0) fr.documents.close(doc);
    };
}

/// The first of the files of the form whose one is `path` that exists.
fn existing(fr: *Frame, arena: Allocator, path: []const u8) Allocator.Error!?[]const u8 {
    const io = fr.io orelse return null;
    const where = form_files.paths(arena, path) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NotAFormFile => return null,
    };
    for (where.paths) |p| {
        if (p.len == 0) continue;
        std.Io.Dir.cwd().access(io, p, .{}) catch continue;
        return p;
    }
    return null;
}

/// The project.s folder with a separator after it, in `buf`, to start a
/// query for a path; empty for the working folder.
pub fn folder(fr: *Frame, buf: []u8) []const u8 {
    const p = fr.projects.current orelse return "";
    if (!fr.projects.named) return "";
    const dir = p.root;
    if (dir.len == 0) return "";
    return std.mem.print(buf, "{s}{s}", .{ dir, std.Io.Dir.path.sep_str }) catch dir;
}
