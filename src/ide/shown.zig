//! Which tabs show the files and forms open, and letting go of those that
//! no tab shows and that have no changes to save.

const std = @import("std");
const designer_view = @import("designer_view.zig");
const designs = @import("designs.zig");
const documents = @import("documents.zig");
const Frame = @import("Frame.zig");
const panels = @import("../ui/__root__.zig").panels;
const text_view = @import("text_view.zig");

/// How many text tabs show `d`.
pub fn textTabs(fr: *const Frame, d: *const documents.Document) usize {
    var n: usize = 0;
    var it: ?*panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (std.mem.eql(u8, t.view, text_view.name) and std.mem.eql(u8, t.expr, d.path)) n += 1;
    };
    return n;
}

/// The setting `name` of the first text tab showing `d` that has one.
pub fn textTabSetting(fr: *const Frame, d: *const documents.Document, name: []const u8) ?[]const u8 {
    var it: ?*panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (!std.mem.eql(u8, t.view, text_view.name) or !std.mem.eql(u8, t.expr, d.path)) continue;
        if (t.setting(name)) |v| return v;
    };
    return null;
}

/// How many designer tabs show the form of `e`.
pub fn designerTabs(fr: *const Frame, e: *const designs.Entry) usize {
    var n: usize = 0;
    var it: ?*panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (t.expr.len != 0 and std.mem.eql(u8, t.view, designer_view.name) and e.hasFile(t.expr)) n += 1;
    };
    return n;
}

/// Lets go of the files and forms no tab shows, but those with changes not
/// saved, which the window asks about before it closes, and forms in the
/// middle of a drag.
pub fn release(fr: *Frame) void {
    var i = fr.documents.list.items.len;
    while (i > 0) {
        i -= 1;
        const d = fr.documents.list.items[i];
        if (!d.buf.isModified() and textTabs(fr, d) == 0) fr.documents.close(d);
    }
    i = fr.designs.list.items.len;
    while (i > 0) {
        i -= 1;
        const e = fr.designs.list.items[i];
        if (e.design()) |d| if (d.busy or d.session.dirty()) continue;
        if (designerTabs(fr, e) == 0) fr.designs.release(e);
    }
}
