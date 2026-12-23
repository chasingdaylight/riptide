//! The file tools of Claude Code's `ide` server (#464): `openFile`,
//! `checkDocumentDirty` and `saveDocument`, answered as VS Code's
//! extension answers them (claudecode.nvim's `PROTOCOL.md`). A file with
//! changes not saved is saved for the agent only once the user says Yes in
//! RIPTIDE's popup (emanspeaks, 2026-12-23; #455), which VS Code's
//! extension does unasked.
const std = @import("std");
const rstd = @import("rstd");
const Frame = @import("../Frame.zig");
const documents = @import("../documents.zig");
const text_view = @import("../text_view.zig");
const panels = @import("../../ui/panels/__root__.zig");
const syntax = @import("../../syntax/__root__.zig");
const samePath = @import("../../project/__root__.zig").CompileCommands.samePath;
const tools = @import("tools.zig");

const Allocator = std.mem.Allocator;
const Reply = tools.Reply;
const path = std.Io.Dir.path;

/// The answer of the tool `req` names, if it is one of these.
pub fn answer(fr: *Frame, arena: Allocator, req: tools.Request) Allocator.Error!?Reply {
    const name = req.call.name;
    const which = std.meta.stringToEnum(enum { openFile, checkDocumentDirty, saveDocument }, name) orelse return null;
    var args: tools.Args = .{ .v = req.call.arguments };
    const file = args.string("filePath");
    if (try args.failure(arena)) |f| return f;
    const p = file orelse return tools.fail("filePath is a string");
    return switch (which) {
        .openFile => try open(fr, arena, p, &args),
        .checkDocumentDirty => {
            const d = find(fr, p) orelse return try notOpen(arena, p);
            return try tools.json(arena, .{ .success = true, .filePath = d.path, .isDirty = d.buf.isModified(), .isUntitled = false });
        },
        .saveDocument => try save(fr, arena, req.serial, p),
    };
}

/// The document of `p`, by its path as Windows compares paths.
pub fn find(fr: *Frame, p: []const u8) ?*documents.Document {
    for (fr.documents.list.items) |d| if (samePath(d.path, p)) return d;
    return null;
}

fn notOpen(arena: Allocator, p: []const u8) Allocator.Error!Reply {
    return tools.json(arena, .{ .success = false, .message = try arena.print("Document not open: {s}", .{p}) });
}

fn save(fr: *Frame, arena: Allocator, serial: u64, p: []const u8) Allocator.Error!Reply {
    const d = find(fr, p) orelse return notOpen(arena, p);
    if (!d.buf.isModified()) return tools.json(arena, .{ .success = true, .filePath = d.path, .saved = false, .message = "Document has no unsaved changes" });
    const title = try arena.print("Let the agent save {s}?", .{path.basename(d.path)});
    const yes = try fr.claude_ide.core.confirm(serial, title, "It has changes not saved, which the agent would then read as the file.") orelse return .asking;
    if (!yes) return tools.json(arena, .{ .success = false, .filePath = d.path, .saved = false, .message = "The user said No in RIPTIDE." });
    const io = fr.io orelse return tools.fail("RIPTIDE cannot write files here");
    fr.documents.save(io, d) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidUtf8 => return tools.json(arena, .{ .success = false, .filePath = d.path, .saved = false, .message = "The text is not valid UTF-8 for a UTF-16 file" }),
        error.CannotWrite => return tools.json(arena, .{ .success = false, .filePath = d.path, .saved = false, .message = "The file could not be written" }),
    };
    fr.projects.markStale();
    fr.setStatus(try arena.print("Saved {s} for the agent", .{path.basename(d.path)}));
    return tools.json(arena, .{ .success = true, .filePath = d.path, .saved = true, .message = "Document saved successfully" });
}

/// Shows the file `p` in a text tab, with `startText` to `endText` (or the
/// line's end) selected where they are found; the focus goes back where
/// it was unless `makeFrontmost` is left out or true.
fn open(fr: *Frame, arena: Allocator, p: []const u8, args: *tools.Args) Allocator.Error!Reply {
    const start_text = args.string("startText");
    const end_text = args.string("endText");
    const frontmost = args.boolean("makeFrontmost") orelse true;
    const to_line_end = args.boolean("selectToEndOfLine") orelse false;
    if (try args.failure(arena)) |f| return f;
    const io = fr.io orelse return tools.fail("RIPTIDE cannot read files here");
    const full = if (path.isAbsolute(p)) p else if (fr.projects.current) |*pr| try path.join(arena, &.{ pr.root, p }) else p;
    const d = find(fr, full) orelse fr.documents.open(io, full) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.FileNotFound => return tools.fail(try arena.print("File not found: {s}", .{full})),
        error.CannotRead, error.FileTooBig, error.InvalidUtf16 => return tools.fail(try arena.print("The file could not be read: {s}", .{full})),
    };
    const before_panel = fr.tree.focused;
    const before_tab = before_panel.selected_tab;
    try fr.openFile(d.path);
    // the active editor even without the focus, as VS Code's
    if (fr.tree.focused.selected_tab) |t| if (fr.textTab(t.id) != null) {
        fr.last_text_tab = t.id;
    };
    if (start_text) |st| try select(fr, d, st, end_text, to_line_end);
    if (!frontmost) {
        fr.tree.focusTab(before_panel, before_tab);
        fr.tree.focusPanel(before_panel);
        return tools.json(arena, .{
            .success = true,
            .filePath = d.path,
            .languageId = if (syntax.Language.fromPath(d.path)) |l| @tagName(l) else "plaintext",
            .lineCount = d.buf.lineCount(),
        });
    }
    return .{ .answer = .{ .text = try arena.print("Opened file: {s}", .{d.path}) } };
}

/// Selects from the first `start` to the first `end` after it (or the end
/// of `start`'s line, or `start` itself), and scrolls the tabs that show
/// it there.
fn select(fr: *Frame, d: *documents.Document, start: []const u8, end: ?[]const u8, to_line_end: bool) Allocator.Error!void {
    const buf = &d.buf;
    const gpa = fr.documents.gpa;
    const all: rstd.text.Range = .{ .min = 0, .max = buf.len() };
    const first = try rstd.text.find.forward(buf, gpa, start, all, .{ .match_case = true }) orelse return;
    var last = first.max;
    if (end) |e| {
        if (try rstd.text.find.forward(buf, gpa, e, .{ .min = first.max, .max = buf.len() }, .{ .match_case = true })) |r| last = r.max;
    }
    if (to_line_end) {
        const row = buf.lineOf(last);
        last = if (row + 1 < buf.lineCount()) buf.lineStart(row + 1) - 1 else buf.len();
    }
    try buf.setSelections(&.{.{ .cursor = last, .mark = first.min }}, 0);
    var it: ?*panels.Panel = fr.tree.root;
    while (it) |pn| : (it = pn.nextPre(fr.tree.root)) for (pn.tabs.items) |t| {
        if (!std.mem.eql(u8, t.view, text_view.name) or !std.mem.eql(u8, t.expr, d.path)) continue;
        (try fr.panel_frame.states.get(text_view.TabState, t.id)).ed.contain_cursor = true;
    };
}

test {
    _ = @import("_test/ide_files.zig");
}
