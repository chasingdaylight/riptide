//! Code actions: the fixes and refactorings a text tab's language server
//! offers for its selection and the problems on the lines it covers
//! (`textDocument/codeAction`), listed under the cursor as the completion's
//! items are; the one chosen made as a rename's edits are (`navigate.zig`),
//! then its command, if it has one, run by the server
//! (`workspace/executeCommand`), whose edits come as the server asks for
//! them (`server_edits.zig`; #317).

const std = @import("std");
const rstd = @import("rstd");
const ask = @import("ask.zig");
const navigate = @import("navigate.zig");
const lsp = @import("../../lsp/__root__.zig");
const project_mod = @import("../../project/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const Document = @import("../documents.zig").Document;
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Answer = lsp.Server.Answer;
const Language = project_mod.Settings.Language;
const code_actions = rstd.lsp.actions;
const completion_list = ui.editor.completion_list;
const core = ui.core;
const features = rstd.lsp.features;
const types = rstd.lsp.types;

pub const Actions = struct {
    pending: ?ask.Pending = null,
    answer: ?Answer = null,
    /// Those that can be made, in the answer's arena, while listed.
    items: []const code_actions.Action = &.{},
    open: bool = false,
    /// The document's path, and its text's version when asked.
    path: std.ArrayList(u8) = .empty,
    version: u64 = 0,
    /// The language whose server was asked.
    lang: ?Language = null,
    list: completion_list.List = .{},
    /// The command of the action chosen last, while its answer is to come.
    command: ?ask.Pending = null,

    pub fn deinit(self: *Actions, gpa: Allocator) void {
        if (self.answer) |*a| a.deinit();
        self.path.deinit(gpa);
    }
};

/// Closes the list, and forgets what was asked for it.
pub fn close(fr: *Frame) Allocator.Error!void {
    const x = &fr.assist.actions;
    if (x.pending) |p| try ask.cancel(fr, p);
    if (x.answer) |*a| a.deinit();
    x.* = .{ .path = x.path, .command = x.command };
}

/// Asks `doc`'s server for the actions at its primary selection, with the
/// problems it published on the lines the selection covers.
pub fn begin(fr: *Frame, arena: Allocator, doc: *Document) Allocator.Error!void {
    const s = ask.serverOf(fr, doc) orelse return fr.setStatus("No language server runs for this file");
    if (!features.provides(s.server.capabilities, "codeActionProvider")) return fr.setStatus("The language server offers no code actions");
    const c = (try ask.current(fr, arena, doc)) orelse return fr.setStatus("No language server runs for this file");
    try close(fr);
    try fr.assist.closeCompletion(fr);
    const sel = doc.buf.primarySelection().range();
    const start = try lsp.positions.positionAt(arena, &doc.buf, sel.min);
    const end = try lsp.positions.positionAt(arena, &doc.buf, sel.max);
    // the server keeps them by the path it was given, which is absolute
    const path = try fr.projects.absolute(arena, fr.io orelse return, doc.path);
    var problems: std.ArrayList(types.Diagnostic) = .empty;
    for (c.server.diagnostics.items) |fd| if (std.mem.eql(u8, fd.path, path)) {
        for (fd.list, 0..) |d, i| if (d.range.start.line <= end.line and d.range.end.line >= start.line and !fd.repeated(i)) try problems.append(arena, d);
    };
    const id = (try c.server.request("textDocument/codeAction", .{
        .textDocument = .{ .uri = c.uri },
        .range = .{ .start = start, .end = end },
        .context = .{ .diagnostics = problems.items },
    })) orelse return;
    const x = &fr.assist.actions;
    x.pending = .{ .lang = c.lang, .id = id };
    x.lang = c.lang;
    x.path.clearRetainingCapacity();
    try x.path.appendSlice(fr.assist.gpa, doc.path);
    x.version = doc.buf.version;
}

/// Takes the answer, once it came, and lists the actions that can be
/// taken; and says when a command chosen failed.
pub fn poll(fr: *Frame) Allocator.Error!void {
    const x = &fr.assist.actions;
    if (x.command) |p| if (ask.take(fr, p)) |a| {
        var ans = a;
        defer ans.deinit();
        x.command = null;
        if (ans.failed) fr.setStatus("The language server could not run the code action");
    } else if (!ask.waiting(fr, p)) {
        x.command = null;
    };
    const p = x.pending orelse return;
    x.answer = ask.take(fr, p) orelse {
        if (!ask.waiting(fr, p)) x.pending = null;
        return;
    };
    x.pending = null;
    const ans = &(x.answer orelse return);
    if (ans.failed) return fr.setStatus("The language server could not list code actions");
    const doc = fr.documents.find(x.path.items) orelse return;
    if (doc.buf.version != x.version) return;
    const arena = ans.arena.allocator();
    const all = code_actions.codeActions(arena, ans.result) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.BadParams => &.{},
    };
    // those that cannot be taken now are left out
    var kept: std.ArrayList(code_actions.Action) = .empty;
    for (all) |a| if (a.disabled == null and (a.edits.len != 0 or a.command != null)) try kept.append(arena, a);
    if (kept.items.len == 0) return fr.setStatus("No code actions here");
    std.mem.sort(code_actions.Action, kept.items, {}, struct {
        fn lt(_: void, a: code_actions.Action, b: code_actions.Action) bool {
            return rank(a) < rank(b);
        }
    }.lt);
    x.items = kept.items;
    x.open = true;
}

/// Fixes come first, then the rest, each with those the server prefers
/// before the others: ZLS prefers its @import sorting too.
fn rank(a: code_actions.Action) u8 {
    const other: u8 = if (std.mem.startsWith(u8, a.kind, "quickfix")) 0 else 2;
    return if (a.preferred) other else other + 1;
}

/// Builds the list, while it is open for `doc`, at `at` within `window`,
/// and makes the action chosen; whether it stays open.
pub fn build(fr: *Frame, s: *core.State, doc: *Document, at: core.PointF32, window: core.Bounds) core.Error!bool {
    const x = &fr.assist.actions;
    if (!x.open) return false;
    if (!std.mem.eql(u8, doc.path, x.path.items) or doc.buf.version != x.version) {
        try close(fr);
        return false;
    }
    const arena = s.buildArena();
    const rows = try arena.alloc(completion_list.Row, x.items.len);
    for (x.items, rows) |a, *r| r.* = .{ .label = a.title, .detail = a.kind };
    var outcome = completion_list.keys(s, &x.list, rows.len);
    if (outcome == .none) outcome = try completion_list.build(s, &x.list, rows, "", at, window, .{ .code = fr.fonts.code, .main = fr.fonts.main });
    switch (outcome) {
        .none => return true,
        .canceled => {},
        .chosen => |i| try take(fr, arena, x.items[i]),
    }
    try close(fr);
    return false;
}

/// Makes the edits of `a`, then runs its command; a command does not run
/// after edits that were not made.
fn take(fr: *Frame, arena: Allocator, a: code_actions.Action) Allocator.Error!void {
    if (a.edits.len != 0) {
        const changed = try navigate.applyEdit(fr, arena, a.edits);
        if (changed == 0) return fr.setStatus("The code action changed nothing");
    }
    const c = a.command orelse return;
    const x = &fr.assist.actions;
    const lang = x.lang orelse return;
    const server = fr.servers.get(lang) orelse return;
    if (x.command) |p| try ask.cancel(fr, p);
    x.command = null;
    const id = if (c.arguments == .null)
        try server.request("workspace/executeCommand", .{ .command = c.command })
    else
        try server.request("workspace/executeCommand", .{ .command = c.command, .arguments = c.arguments });
    x.command = .{ .lang = lang, .id = id orelse return fr.setStatus("No language server runs for this file") };
}
