//! Undo and redo in a text tab (emanspeaks, 2026-12-22; #413, #146): the
//! file's tree alone, but where its step is one half of a designer step
//! that changed both files of a C form, the window first asks, in its own
//! popup, whether the other file's half goes with it.

const std = @import("std");
const text = @import("rstd").text;
const popup = @import("popup.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const panels = ui.panels;

pub const Which = enum { undo, redo };

/// The question waiting for its answer: the text tab, and what it does.
pub const Asked = struct { tab: panels.Panel.Id, which: Which };

const detail = "The designer made this change in both of the form's files.";

/// Undoes or redoes the file of the text tab `t`, or asks first about the
/// other half of its step.
pub fn run(fr: *Frame, t: *panels.Tab, which: Which) Allocator.Error!void {
    const d = fr.documents.find(t.expr) orelse return;
    if (partnerOf(fr, &d.buf, which) != null) {
        fr.link_asked = .{ .tab = t.id, .which = which };
        return;
    }
    try step(fr, t, which, false);
}

/// Asks the question `run` left, if any and no other is asked, over
/// `window`; an answer given makes the step.
pub fn build(fr: *Frame, s: *core.State, window: core.Bounds) core.Error!void {
    const asked = fr.link_asked orelse return;
    if (popup.asking(fr) != null) return;
    const t = fr.textTab(asked.tab) orelse {
        fr.link_asked = null;
        return;
    };
    const d = fr.documents.find(t.expr) orelse {
        fr.link_asked = null;
        return;
    };
    const other = partnerOf(fr, &d.buf, asked.which) orelse {
        // the other half went meanwhile
        fr.link_asked = null;
        return step(fr, t, asked.which, false);
    };
    const title = try s.buildArena().print("Also {t} the linked change in {s}?", .{ asked.which, std.Io.Dir.path.basename(other.path) });
    const answer = try popup.ask(s, title, detail, window) orelse return;
    fr.link_asked = null;
    try step(fr, t, asked.which, answer == .yes);
}

/// The other file of the form of `buf`, and the state to take it to with
/// an undo or redo of `buf`, when its step is one half of a designer step.
fn partnerOf(fr: *const Frame, buf: *const text.Buffer, which: Which) ?struct { buf: *text.Buffer, to: u64, path: []const u8 } {
    const owner = fr.designs.ofBuffer(buf) orelse return null;
    const link = if (owner.design.session.link) |*l| l else return null;
    const where = owner.design.where orelse return null;
    const p = link.partner(owner.part, switch (which) {
        .undo => .undo,
        .redo => .redo,
    }) orelse return null;
    const other = link.buffers[p.part] orelse return null;
    return .{ .buf = other, .to = p.to, .path = where.paths[p.part] };
}

/// Undoes or redoes the tab's file, and with `both` the other half too.
fn step(fr: *Frame, t: *panels.Tab, which: Which, both: bool) Allocator.Error!void {
    const d = fr.documents.find(t.expr) orelse return;
    const other = if (both) partnerOf(fr, &d.buf, which) else null;
    const done = switch (which) {
        .undo => try d.buf.undo(),
        .redo => try d.buf.redo(),
    };
    if (other) |o| _ = try o.buf.goTo(o.to);
    if (done) (try fr.panel_frame.states.get(text_view.TabState, t.id)).ed.contain_cursor = true;
}
