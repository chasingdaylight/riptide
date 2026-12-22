//! Formatting a text tab's file, or its selection, through its language
//! server (`textDocument/formatting`, `textDocument/rangeFormatting`: `zig
//! fmt` in ZLS, clang-format in clangd), the edits made as one step of its
//! history; and saving after them where the project formats on save.

const std = @import("std");
const rstd = @import("rstd");
const ask = @import("ask.zig");
const navigate = @import("navigate.zig");
const whitespace = @import("../whitespace.zig");
const lsp = @import("../../lsp/__root__.zig");
const Document = @import("../documents.zig").Document;
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Tab = @import("../../ui/__root__.zig").panels.Tab;
const features = rstd.lsp.features;
const nav = rstd.lsp.navigation;

/// The string of the `save` that follows a formatting, which formats no more.
pub const formatted = "formatted";

/// A formatting asked for.
pub const Format = struct {
    pending: ?ask.Pending = null,
    /// The document's path, its text's version when asked, and the tab to
    /// save it from once formatted, if it is to be saved.
    path: std.ArrayList(u8) = .empty,
    version: u64 = 0,
    save_tab: ?u64 = null,

    pub fn deinit(self: *Format, gpa: Allocator) void {
        self.path.deinit(gpa);
    }
};

/// Asks `doc`'s server to format it, or its primary selection when
/// `selection`, with the indentation `tab` types; then to save it from
/// `tab`, if `save`. False, the status bar saying why unless it is to be
/// saved, when it cannot be asked.
pub fn begin(fr: *Frame, arena: Allocator, doc: *Document, tab: *const Tab, selection: bool, save: bool) Allocator.Error!bool {
    const save_tab: ?u64 = if (save) tab.id else null;
    const f = &fr.assist.format;
    const s = ask.serverOf(fr, doc) orelse return refuse(fr, save_tab, "No language server runs for this file");
    const provider = if (selection) "documentRangeFormattingProvider" else "documentFormattingProvider";
    if (!features.provides(s.server.capabilities, provider)) return refuse(fr, save_tab, "The language server cannot format this");
    const sel = doc.buf.primarySelection().range();
    if (selection and sel.len() == 0) return refuse(fr, save_tab, "Nothing is selected");
    const c = (try ask.current(fr, arena, doc)) orelse return refuse(fr, save_tab, "No language server runs for this file");
    if (f.pending) |p| try ask.cancel(fr, p);
    f.pending = null;
    const td = .{ .uri = c.uri };
    const indent = try whitespace.indent(fr, tab, doc);
    const options = .{ .tabSize = if (indent.tabs) try whitespace.tabWidth(fr) else indent.width, .insertSpaces = !indent.tabs };
    const id = if (selection) try c.server.request("textDocument/rangeFormatting", .{
        .textDocument = td,
        .range = .{ .start = try lsp.positions.positionAt(arena, &doc.buf, sel.min), .end = try lsp.positions.positionAt(arena, &doc.buf, sel.max) },
        .options = options,
    }) else try c.server.request("textDocument/formatting", .{ .textDocument = td, .options = options });
    f.pending = .{ .lang = c.lang, .id = id orelse return false };
    f.path.clearRetainingCapacity();
    try f.path.appendSlice(fr.assist.gpa, doc.path);
    f.version = doc.buf.version;
    f.save_tab = save_tab;
    return true;
}

fn refuse(fr: *Frame, save_tab: ?u64, why: []const u8) bool {
    if (save_tab == null) fr.setStatus(why);
    return false;
}

/// Takes the answer, once it came: makes its edits, if the text is still
/// what was formatted, then saves where that was asked.
pub fn poll(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const f = &fr.assist.format;
    const p = f.pending orelse return;
    var a = ask.take(fr, p) orelse {
        if (ask.waiting(fr, p)) return;
        f.pending = null;
        return saveAfter(fr);
    };
    defer a.deinit();
    f.pending = null;
    const doc = fr.documents.find(f.path.items) orelse return;
    if (a.failed) {
        fr.setStatus("The language server could not format this");
    } else if (doc.buf.version != f.version) {
        fr.setStatus("Not formatted: the text changed meanwhile");
    } else {
        const edits = features.textEdits(a.arena.allocator(), a.result) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadParams => &.{},
        };
        const uri = (try ask.current(fr, arena, doc) orelse return saveAfter(fr)).uri;
        if (edits.len != 0) _ = try navigate.applyEdit(fr, arena, &.{nav.FileEdits{ .uri = uri, .edits = edits }}, "formatting");
        if (f.save_tab == null) fr.setStatus(if (edits.len == 0) "Already formatted" else "Formatted");
    }
    try saveAfter(fr);
}

/// Saves the file formatted, if that was asked.
fn saveAfter(fr: *Frame) Allocator.Error!void {
    const f = &fr.assist.format;
    const tab = f.save_tab orelse return;
    f.save_tab = null;
    try fr.queue.push("save", .{ .tab = tab, .string = formatted });
}
