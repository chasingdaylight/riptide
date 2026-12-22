//! The outline of the document a text tab last showed with the focus: its
//! symbols as its language server gives them (`documentSymbol`), asked for
//! again as its text changes, one request at a time, the last answer shown
//! meanwhile.

const std = @import("std");
const rstd = @import("rstd");
const ask = @import("ask.zig");
const lsp = @import("../../lsp/__root__.zig");
const text_view = @import("../text_view.zig");
const Document = @import("../documents.zig").Document;
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Answer = lsp.Server.Answer;
const features = rstd.lsp.features;
const nav = rstd.lsp.navigation;

const none = std.math.maxInt(u64);

pub const Outline = struct {
    /// The document it is of, and its version asked for.
    path: std.ArrayList(u8) = .empty,
    asked_version: u64 = none,
    pending: ?ask.Pending = null,
    answer: ?Answer = null,
    symbols: []const nav.Symbol = &.{},

    pub fn deinit(self: *Outline, gpa: Allocator) void {
        if (self.answer) |*a| a.deinit();
        self.path.deinit(gpa);
    }
};

/// Asks again, of a server started since.
pub fn forget(o: *Outline) void {
    o.asked_version = none;
    o.pending = null;
}

/// The document of the text tab that last had the focus, while one shows.
pub fn documentShown(fr: *Frame) ?*Document {
    const p = fr.tree.panelFromId(fr.last_text_panel) orelse return null;
    const t = p.selected_tab orelse return null;
    if (!std.mem.eql(u8, t.view, text_view.name)) return null;
    return fr.documents.find(t.expr);
}

/// Asks for `doc`'s symbols where its server gives them and the outline is
/// of another document or an older text.
pub fn follow(fr: *Frame, arena: Allocator, doc: *Document) Allocator.Error!void {
    const o = &fr.assist.outline;
    const same = std.mem.eql(u8, o.path.items, doc.path);
    if (same and (o.pending != null or o.asked_version == doc.buf.version)) return;
    if (!same) {
        if (o.pending) |p| try ask.cancel(fr, p);
        o.pending = null;
        if (o.answer) |*a| a.deinit();
        o.answer = null;
        o.symbols = &.{};
        o.path.clearRetainingCapacity();
        try o.path.appendSlice(fr.assist.gpa, doc.path);
        o.asked_version = none;
    }
    const s = ask.serverOf(fr, doc) orelse return;
    if (!features.provides(s.server.capabilities, "documentSymbolProvider")) return;
    const c = (try ask.current(fr, arena, doc)) orelse return;
    const id = (try c.server.request("textDocument/documentSymbol", .{ .textDocument = .{ .uri = c.uri } })) orelse return;
    o.pending = .{ .lang = c.lang, .id = id };
    o.asked_version = doc.buf.version;
}

/// Takes the answer once it comes.
pub fn poll(fr: *Frame) Allocator.Error!void {
    const o = &fr.assist.outline;
    const p = o.pending orelse return;
    var a = ask.take(fr, p) orelse {
        if (!ask.waiting(fr, p)) o.pending = null;
        return;
    };
    o.pending = null;
    const found = if (a.failed) null else nav.symbols(a.arena.allocator(), a.result) catch |err| switch (err) {
        error.OutOfMemory => {
            a.deinit();
            return error.OutOfMemory;
        },
        error.BadParams => null,
    };
    const symbols = found orelse return a.deinit();
    if (o.answer) |*old| old.deinit();
    o.answer = a;
    o.symbols = symbols;
}
