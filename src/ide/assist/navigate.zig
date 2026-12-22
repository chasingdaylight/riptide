//! Going about code with the language server: to a name's definition or
//! declaration (a list of places where there are several), the references
//! to it in a list, renaming it in every file, and the workspace's symbols
//! in the palette. A list of places is the lister's, each row going to its
//! place (`find_code_location`).

const std = @import("std");
const rstd = @import("rstd");
const ask = @import("ask.zig");
const file_tabs = @import("../file_tabs.zig");
const lsp = @import("../../lsp/__root__.zig");
const problems = @import("../problems.zig");
const project_mod = @import("../../project/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const Document = @import("../documents.zig").Document;
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Answer = lsp.Server.Answer;
const positions = lsp.positions;
const Item = ui.commands.Item;
const Language = project_mod.Settings.Language;
const features = rstd.lsp.features;
const nav = rstd.lsp.navigation;
const text = rstd.text;
const types = rstd.lsp.types;

/// The lister's tags for a list of places and for the symbols alone.
pub const locations_tag = "locations";
pub const symbols_tag = "symbols";

/// Symbols are asked for once this much is typed.
pub const min_query = 2;

const language_count = @typeInfo(Language).@"enum".field_names.len;

pub const Kind = enum { definition, declaration, references, rename };

pub const Nav = struct {
    pending: ?ask.Pending = null,
    kind: Kind = .definition,
    /// The answer the list of places is in.
    answer: ?Answer = null,
    items: []const Item = &.{},
};

/// The workspace's symbols for what the palette has typed, from each
/// language's server.
pub const Symbols = struct {
    asked: std.ArrayList(u8) = .empty,
    pending: [language_count]?ask.Pending = @splat(null),
    answers: [language_count]?Answer = @splat(null),
    items: [language_count][]const Item = @splat(&.{}),
};

/// Forgets what `nav` and `symbols` hold.
pub fn deinit(gpa: Allocator, n: *Nav, symbols: *Symbols) void {
    if (n.answer) |*a| a.deinit();
    for (&symbols.answers) |*a| if (a.*) |*x| x.deinit();
    symbols.asked.deinit(gpa);
}

fn provider(kind: Kind) []const u8 {
    return switch (kind) {
        .definition => "definitionProvider",
        .declaration => "declarationProvider",
        .references => "referencesProvider",
        .rename => "renameProvider",
    };
}

/// Asks `doc`'s server about the name at its cursor, for `kind`; a rename
/// to `new_name`. The status bar says why where it cannot.
pub fn begin(fr: *Frame, arena: Allocator, doc: *Document, kind: Kind, new_name: []const u8) Allocator.Error!void {
    const n = &fr.assist.nav;
    const s = ask.serverOf(fr, doc) orelse return fr.setStatus("No language server runs for this file");
    if (!features.provides(s.server.capabilities, provider(kind))) return fr.setStatus("The language server cannot do that");
    if (n.pending) |p| try ask.cancel(fr, p);
    n.pending = null;
    const w = (try ask.where(fr, arena, doc, doc.buf.primarySelection().cursor)) orelse return;
    const td = .{ .uri = w.uri };
    const id = switch (kind) {
        .definition => try w.server.request("textDocument/definition", .{ .textDocument = td, .position = w.position }),
        .declaration => try w.server.request("textDocument/declaration", .{ .textDocument = td, .position = w.position }),
        .references => try w.server.request("textDocument/references", .{ .textDocument = td, .position = w.position, .context = .{ .includeDeclaration = true } }),
        .rename => try w.server.request("textDocument/rename", .{ .textDocument = td, .position = w.position, .newName = new_name }),
    };
    n.pending = .{ .lang = w.lang, .id = id orelse return };
    n.kind = kind;
}

/// Takes the answers come.
pub fn poll(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const n = &fr.assist.nav;
    if (n.pending) |p| if (ask.take(fr, p)) |a| {
        n.pending = null;
        try answered(fr, arena, a);
    } else if (!ask.waiting(fr, p)) {
        n.pending = null;
    };
    const s = &fr.assist.symbols;
    for (&s.pending, &s.answers, &s.items) |*p, *keep, *items| {
        const q = p.* orelse continue;
        var a = ask.take(fr, q) orelse {
            if (!ask.waiting(fr, q)) p.* = null;
            continue;
        };
        p.* = null;
        if (keep.*) |*old| old.deinit();
        keep.* = null;
        items.* = &.{};
        const found = nav.symbols(a.arena.allocator(), a.result) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadParams => {
                a.deinit();
                continue;
            },
        };
        items.* = try symbolItems(fr, a.arena.allocator(), found);
        keep.* = a;
    }
}

fn answered(fr: *Frame, arena: Allocator, got: Answer) Allocator.Error!void {
    const n = &fr.assist.nav;
    var a = got;
    if (a.failed) {
        a.deinit();
        return fr.setStatus("The language server did not answer that");
    }
    if (n.kind == .rename) {
        defer a.deinit();
        const files = nav.workspaceEdit(a.arena.allocator(), a.result) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadParams => &.{},
        };
        const changed = (try applyEdit(fr, arena, files, "rename")) orelse return;
        return fr.setStatus(switch (changed) {
            0 => "Nothing was renamed",
            1 => "Renamed in 1 file",
            else => try arena.print("Renamed in {d} files", .{changed}),
        });
    }
    const places = nav.locations(a.arena.allocator(), a.result) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.BadParams => &.{},
    };
    const items = try locationItems(fr, a.arena.allocator(), places);
    if (items.len == 0) {
        a.deinit();
        return fr.setStatus(switch (n.kind) {
            .references => "No references found",
            else => "No definition found",
        });
    }
    if (items.len == 1 and n.kind != .references) {
        defer a.deinit();
        return problems.findCodeLocation(fr, items[0].string, arena);
    }
    if (n.answer) |*old| old.deinit();
    n.answer = a;
    n.items = items;
    fr.lister.openItems(locations_tag, .zero);
}

/// A place as `path:line:column`, the column in bytes where the file is
/// open, with the text of its line, in `arena`.
fn place(fr: *Frame, arena: Allocator, uri: []const u8, p: types.Position) Allocator.Error!?struct { path: []const u8, line: u32, column: u64, text: []const u8 } {
    const path = (try types.pathFromUri(arena, uri)) orelse return null;
    const doc = fr.documents.find(try problems.openPath(fr, arena, path)) orelse
        return .{ .path = path, .line = p.line + 1, .column = p.character + 1, .text = "" };
    const off = try positions.offsetAt(arena, &doc.buf, p);
    const row = doc.buf.lineOf(off);
    const line = doc.buf.lineRange(row);
    const line_text = std.mem.trim(u8, try doc.buf.slice(arena, line), " \t");
    return .{ .path = doc.path, .line = @intCast(row + 1), .column = off - line.min + 1, .text = line_text };
}

/// The rows of `places`, in `arena`.
fn locationItems(fr: *Frame, arena: Allocator, places: []const nav.Location) Allocator.Error![]const Item {
    var out: std.ArrayList(Item) = .empty;
    for (places) |l| {
        const at = (try place(fr, arena, l.uri, l.range.start)) orelse continue;
        try out.append(arena, .{
            .name = try arena.print("{s}:{d}", .{ std.Io.Dir.path.basename(at.path), at.line }),
            .detail = at.text,
            .command = "find_code_location",
            .string = try arena.print("{s}:{d}:{d}", .{ at.path, at.line, at.column }),
        });
    }
    return out.items;
}

/// The rows of a workspace's `symbols`, in `arena`.
fn symbolItems(fr: *Frame, arena: Allocator, symbols: []const nav.Symbol) Allocator.Error![]const Item {
    var out: std.ArrayList(Item) = .empty;
    for (symbols) |s| {
        const at = (try place(fr, arena, s.uri, s.range.start)) orelse continue;
        const where = try arena.print("{s}:{d}", .{ std.Io.Dir.path.basename(at.path), at.line });
        try out.append(arena, .{
            .name = s.name,
            .detail = if (s.container.len != 0) try arena.print("{s}  {s}", .{ s.container, where }) else where,
            .command = "find_code_location",
            .string = try arena.print("{s}:{d}:{d}", .{ at.path, at.line, at.column }),
        });
    }
    return out.items;
}

/// Asks each running server for the workspace's symbols matching `query`,
/// when it is long enough and has changed.
pub fn askSymbols(fr: *Frame, query: []const u8) Allocator.Error!void {
    const s = &fr.assist.symbols;
    if (query.len < min_query or std.mem.eql(u8, s.asked.items, query)) return;
    s.asked.clearRetainingCapacity();
    try s.asked.appendSlice(fr.assist.gpa, query);
    for (std.enums.values(Language), &s.pending) |lang, *p| {
        if (p.*) |q| try ask.cancel(fr, q);
        p.* = null;
        const server = fr.servers.get(lang) orelse continue;
        if (server.state != .running or !features.provides(server.capabilities, "workspaceSymbolProvider")) continue;
        const id = (try server.request("workspace/symbol", .{ .query = query })) orelse continue;
        p.* = .{ .lang = lang, .id = id };
    }
}

/// The symbols' rows for `query`: those answered for it, none before.
pub fn symbolRows(fr: *Frame, arena: Allocator, query: []const u8) Allocator.Error![]const Item {
    const s = &fr.assist.symbols;
    if (query.len < min_query) return &.{};
    var out: std.ArrayList(Item) = .empty;
    for (s.items) |items| try out.appendSlice(arena, items);
    return out.items;
}

/// Makes `files`' edits, each file's as one step, opening a tab for a file
/// not open; how many files changed. A form's file is shown as text first,
/// since the designer reads its form from the files (#225); none changes
/// while such a form has changes not saved (null, the status bar saying
/// why, naming `what` makes them). The focus stays where it was.
pub fn applyEdit(fr: *Frame, arena: Allocator, files: []const nav.FileEdits, what: []const u8) Allocator.Error!?usize {
    const io = fr.io orelse return 0;
    const panel = fr.tree.focused;
    const tab = panel.selected_tab;
    // each file by the path its tab shows it by, if one does
    const paths = try arena.alloc([]const u8, files.len);
    for (files, paths) |f, *p| {
        const path = (try types.pathFromUri(arena, f.uri)) orelse "";
        p.* = if (path.len != 0) try problems.openPath(fr, arena, path) else "";
        const e = fr.designs.find(p.*) orelse continue;
        if (file_tabs.unsavedForm(e)) |d| {
            fr.setStatus(try arena.print("Save {s} first: the {s} changes its files.", .{ std.Io.Dir.path.basename(d.sourcePath()), what }));
            return null;
        }
    }
    var changed: usize = 0;
    for (files, paths) |f, at| {
        if (at.len == 0) continue;
        if (fr.designs.find(at)) |e| try file_tabs.formAsText(fr, e, arena);
        const doc = fr.documents.find(at) orelse blk: {
            const d = fr.documents.open(io, at) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => continue,
            };
            try file_tabs.openFile(fr, d.path);
            break :blk d;
        };
        var reps: std.ArrayList(text.Replacement) = .empty;
        for (f.edits) |e| {
            const a = try positions.offsetAt(arena, &doc.buf, e.range.start);
            const b = try positions.offsetAt(arena, &doc.buf, e.range.end);
            try reps.append(arena, .{ .range = .{ .min = @min(a, b), .max = @max(a, b) }, .text = e.new_text });
        }
        std.mem.sort(text.Replacement, reps.items, {}, struct {
            fn lt(_: void, x: text.Replacement, y: text.Replacement) bool {
                return x.range.min < y.range.min;
            }
        }.lt);
        doc.buf.edit(reps.items, null, 0, .other) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            // a server's edits that overlap or fall outside the text change nothing
            error.RangeOutsideText, error.RangesOverlap => continue,
        };
        changed += 1;
    }
    if (tab) |t| fr.tree.focusTab(panel, t);
    fr.tree.focusPanel(panel);
    return changed;
}
