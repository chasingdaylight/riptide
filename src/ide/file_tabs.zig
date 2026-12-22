//! The tabs that show files: a form's in a designer tab, any other in a
//! text tab, one tab for each file; the query that opens one; and the
//! switch between a form's text and its designer.

const std = @import("std");
const designer_view = @import("designer_view.zig");
const form_files = @import("../code/files.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const panels = ui.panels;

/// Opens the query for a path in the text tab `id`, or in a new text tab
/// that shows no file, starting at the Files view's folder.
pub fn openQuery(fr: *Frame, id: panels.Panel.Id) Allocator.Error!void {
    const tab = fr.textTab(id) orelse t: {
        const panel = textPanel(fr);
        const t = try fr.tree.openTab(panel, text_view.name);
        fr.tree.focusPanel(panel);
        break :t t;
    };
    const q = &(try fr.panel_frame.states.get(text_view.TabState, tab.id)).query;
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const dir = fr.browser.dir;
    const start = if (dir.len == 0) "" else std.mem.print(&buf, "{s}{s}", .{ dir, std.Io.Dir.path.sep_str }) catch dir;
    q.begin(.open, start);
}

/// Shows the file `path`, a form's in a designer tab and any other in a
/// text tab: the tab that shows it if one does, in either view, the
/// focused tab of its view if that shows no file, or a new one in the
/// panel that last showed a file, or the largest. A form's file that gave
/// no form is read again.
pub fn openFile(fr: *Frame, path: []const u8) Allocator.Error!void {
    if (path.len == 0) return;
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
/// a file, or the largest.
fn textPanel(fr: *Frame) *panels.Panel {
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
        if (share > largest_share) {
            largest = p;
            largest_share = share;
        }
    }
    return text_panel orelse largest;
}

/// Shows the form of the designer tab `id` as text (`.code`), or the form's
/// file of the text tab `id` in the designer, in the same tab. The view
/// left must have no changes that are not saved, since the other reads the
/// files; otherwise, or when the file gives no form, the status bar says
/// why.
pub fn switchView(fr: *Frame, id: panels.Panel.Id, to: enum { code, designer }, arena: Allocator) Allocator.Error!void {
    const t = fr.tree.tabFromId(id) orelse return;
    if (t.expr.len == 0) return;
    switch (to) {
        .code => {
            if (!std.mem.eql(u8, t.view, designer_view.name)) return;
            if (fr.designs.find(t.expr)) |e| if (e.design()) |d| {
                if (d.busy) return;
                if (d.session.dirty()) return fr.setStatus("Save the form first: its text is read from its files.");
                // the text read before the form was last saved
                if (d.where) |w| for (w.paths) |p| if (p.len != 0) fr.documents.forgetSaved(p);
            };
            try fr.tree.setTabView(t, text_view.name);
        },
        .designer => {
            if (fr.textTab(id) == null or !form_files.isFormFile(t.expr)) return;
            if (fr.documents.find(t.expr)) |doc| if (doc.buf.isModified()) {
                return fr.setStatus("Save the file first: the designer reads the form from its files.");
            };
            if (try fr.designs.reload(fr.io orelse return, arena, t.expr)) |why| return fr.setStatus(why);
            try fr.tree.setTabView(t, designer_view.name);
        },
    }
}
