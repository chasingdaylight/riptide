//! What the language servers say as code is written in a text tab: the
//! completion list, the call helper (signature help) and hover, asked for
//! as the text changes, the cursor moves or the mouse rests
//! (`follow.zig`), taken as their answers come (`poll`), and shown
//! floating over the text (`floating.zig`); and the semantic tokens of
//! the documents shown (`semantic.zig`); going to definitions and
//! references, renaming, the workspace's symbols (`navigate.zig`), the
//! outline (`outline.zig`), formatting (`format.zig`) and code actions
//! (`actions.zig`).

const std = @import("std");
const rstd = @import("rstd");
const actions_mod = @import("actions.zig");
const ask = @import("ask.zig");
const format_mod = @import("format.zig");
const navigate = @import("navigate.zig");
const outline_mod = @import("outline.zig");
const semantic_mod = @import("semantic.zig");
const server_edits = @import("server_edits.zig");
const lsp = @import("../../lsp/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Answer = lsp.Server.Answer;
const PointF32 = ui.core.PointF32;
const editor = ui.editor;
const features = rstd.lsp.features;

const Assist = @This();

/// How long the mouse rests on a word before what it is is asked for, in
/// seconds, as the RAD Debugger's hover evaluation waits
/// (`hover_eval_open_delay_us` in `rd_window_frame`,
/// `src/raddbg/raddbg_core.c`, commit d33d0a49 of EpicGames/raddebugger;
/// MIT, Copyright (c) Epic Games Tools).
pub const hover_delay = 0.4;

pub const Completion = struct {
    pending: ?ask.Pending = null,
    /// Its items, sorted by their sort text, are shown.
    open: bool = false,
    /// Where the word its items replace starts.
    start: u64 = 0,
    answer: ?Answer = null,
    items: []const features.CompletionItem = &.{},
    incomplete: bool = false,
    list: editor.completion_list.List = .{},
};

pub const Call = struct {
    pending: ?ask.Pending = null,
    /// Asked for again once the pending one is answered.
    again: bool = false,
    answer: ?Answer = null,
    shown: ?editor.call_helper.Call = null,
};

pub const Hover = struct {
    pending: ?ask.Pending = null,
    /// The word the mouse rests on, as bytes of the text, and since when.
    word: ?[2]u64 = null,
    since: f64 = 0,
    asked: bool = false,
    anchor: PointF32 = .{ .x = 0, .y = 0 },
    /// The notes at the word, then what the server says of it.
    arena: std.heap.ArenaAllocator,
    answer: ?Answer = null,
    notes: []const editor.Note = &.{},
    text: []const u8 = "",
    /// The mouse was over the box in the last build.
    over: bool = false,
};

gpa: Allocator,
/// The text tab it is about, by ID; 0 for none.
tab: u64 = 0,
/// The last build's time, in seconds.
clock: f64 = 0,
/// Under the primary cursor of that tab, in the last build.
cursor_anchor: ?PointF32 = null,
/// The text view followed the tab since the floating views were built.
built: bool = false,
/// Where the word starts whose list Escape closed: not opened again as it
/// is typed on.
dismissed: u64 = std.math.maxInt(u64),
completion: Completion = .{},
call: Call = .{},
hover: Hover,
/// The documents' semantic tokens.
semantic: semantic_mod.Store = .{},
/// Going to a definition, the references, a rename; the workspace's symbols.
nav: navigate.Nav = .{},
symbols: navigate.Symbols = .{},
/// The Symbols view's.
outline: outline_mod.Outline = .{},
/// A formatting asked for.
format: format_mod.Format = .{},
/// The code actions asked for, or listed.
actions: actions_mod.Actions = .{},
/// The servers' starts counted when last polled (`Servers.starts`).
starts_seen: u64 = 0,

pub fn init(gpa: Allocator) Assist {
    return .{ .gpa = gpa, .hover = .{ .arena = .init(gpa) } };
}

pub fn deinit(self: *Assist) void {
    drop(&self.completion.answer);
    drop(&self.call.answer);
    drop(&self.hover.answer);
    self.hover.arena.deinit();
    self.semantic.deinit(self.gpa);
    navigate.deinit(self.gpa, &self.nav, &self.symbols);
    self.outline.deinit(self.gpa);
    self.format.deinit(self.gpa);
    self.actions.deinit(self.gpa);
}

fn drop(a: *?Answer) void {
    if (a.*) |*x| x.deinit();
    a.* = null;
}

fn cancel(fr: *Frame, p: *?ask.Pending) Allocator.Error!void {
    if (p.*) |q| try ask.cancel(fr, q);
    p.* = null;
}

/// Closes the completion list, and forgets what was asked for it.
pub fn closeCompletion(self: *Assist, fr: *Frame) Allocator.Error!void {
    try cancel(fr, &self.completion.pending);
    drop(&self.completion.answer);
    self.completion = .{};
}

/// Closes the call helper.
pub fn closeCall(self: *Assist, fr: *Frame) Allocator.Error!void {
    try cancel(fr, &self.call.pending);
    drop(&self.call.answer);
    self.call = .{};
}

/// Closes the hover box, and starts waiting again.
pub fn closeHover(self: *Assist, fr: *Frame) Allocator.Error!void {
    try cancel(fr, &self.hover.pending);
    drop(&self.hover.answer);
    _ = self.hover.arena.reset(.retain_capacity);
    self.hover = .{ .arena = self.hover.arena };
}

/// Closes everything, for another tab or none.
pub fn closeAll(self: *Assist, fr: *Frame) Allocator.Error!void {
    try self.closeCompletion(fr);
    try self.closeCall(fr);
    try self.closeHover(fr);
    // an answer still to come is listed once the lister closes, for its own file alone
    if (self.actions.open) try actions_mod.close(fr);
    self.cursor_anchor = null;
}

/// Takes the answers come since the last frame.
pub fn poll(self: *Assist, fr: *Frame, arena: Allocator) Allocator.Error!void {
    if (self.completion.pending) |p| if (ask.take(fr, p)) |a| {
        self.completion.pending = null;
        try self.takeCompletion(fr, a);
    } else if (!ask.waiting(fr, p)) try self.closeCompletion(fr);
    if (self.call.pending) |p| if (ask.take(fr, p)) |a| {
        self.call.pending = null;
        try self.takeCall(a);
    } else if (!ask.waiting(fr, p)) try self.closeCall(fr);
    if (self.hover.pending) |p| if (ask.take(fr, p)) |a| {
        self.hover.pending = null;
        try self.takeHover(a);
    } else if (!ask.waiting(fr, p)) {
        self.hover.pending = null;
    };
    // what was asked of servers since stopped is asked of the new ones
    if (fr.servers.starts != self.starts_seen) {
        self.starts_seen = fr.servers.starts;
        outline_mod.forget(&self.outline);
        semantic_mod.forget(&self.semantic);
    }
    try semantic_mod.poll(fr);
    try navigate.poll(fr, arena);
    try outline_mod.poll(fr);
    try format_mod.poll(fr, arena);
    try actions_mod.poll(fr);
    try server_edits.poll(fr, arena);
}

fn takeCompletion(self: *Assist, fr: *Frame, a: Answer) Allocator.Error!void {
    drop(&self.completion.answer);
    self.completion.answer = a;
    const ans = &(self.completion.answer orelse return);
    const arena = ans.arena.allocator();
    const list = features.completionList(arena, ans.result) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.BadParams => features.CompletionList{},
    };
    if (list.items.len == 0) return self.closeCompletion(fr);
    const items = try arena.dupe(features.CompletionItem, list.items);
    std.mem.sort(features.CompletionItem, items, {}, struct {
        fn lt(_: void, x: features.CompletionItem, y: features.CompletionItem) bool {
            return std.mem.lessThan(u8, x.sort_text, y.sort_text);
        }
    }.lt);
    const was_open = self.completion.open;
    self.completion.items = items;
    self.completion.incomplete = list.incomplete;
    self.completion.open = true;
    if (!was_open) self.completion.list = .{};
}

fn takeCall(self: *Assist, a: Answer) Allocator.Error!void {
    drop(&self.call.answer);
    self.call.answer = a;
    const ans = &(self.call.answer orelse return);
    const help = features.signatureHelp(ans.arena.allocator(), ans.result) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.BadParams => null,
    };
    const act = (help orelse {
        self.call.shown = null;
        return;
    }).active() orelse return;
    const sig = act.signature;
    var call: editor.call_helper.Call = .{ .label = sig.label };
    if (sig.documentation) |d| call.documentation = d.value;
    if (act.parameter) |i| if (i < sig.parameters.len) {
        const p = sig.parameters[i];
        call.active_start = p.start;
        call.active_end = p.end;
        if (p.documentation) |d| call.documentation = d.value;
    };
    self.call.shown = call;
}

fn takeHover(self: *Assist, a: Answer) Allocator.Error!void {
    drop(&self.hover.answer);
    self.hover.answer = a;
    const ans = &(self.hover.answer orelse return);
    const h = features.hover(ans.arena.allocator(), ans.result) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.BadParams => null,
    };
    self.hover.text = if (h) |x| x.contents.value else "";
}

/// Whether the hover box has something to show.
pub fn hoverShown(self: *const Assist) bool {
    return self.hover.asked and (self.hover.notes.len != 0 or self.hover.text.len != 0);
}
