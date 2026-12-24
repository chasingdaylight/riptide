//! The diagnostics a server published, kept per file as it gave them, for
//! its code actions, and as problems: one that is there twice shown once,
//! a message of several lines as one line, the places a diagnostic names
//! (`relatedInformation`) as notes after it, and clang-tidy's marked as such,
//! with the check's name after the message, as clang-tidy itself writes it.

const std = @import("std");
const types = @import("rstd").lsp.types;
const analysis = @import("../project/analysis.zig");
const samePath = @import("../project/CompileCommands.zig").samePath;
const Problem = @import("../project/problems.zig").Problem;
const Server = @import("Server.zig");

const Allocator = std.mem.Allocator;

/// The diagnostics of one file, in their own arena.
pub const FileDiagnostics = struct {
    arena: std.heap.ArenaAllocator,
    path: []const u8,
    list: []const types.Diagnostic,
};

/// Keeps the diagnostics `p` gives for its file, in place of those before.
pub fn keep(self: *Server, p: types.PublishDiagnostics) Allocator.Error!void {
    var fd: FileDiagnostics = .{ .arena = .init(self.gpa), .path = "", .list = &.{} };
    errdefer fd.arena.deinit();
    const a = fd.arena.allocator();
    fd.path = try types.pathFromUri(a, p.uri) orelse return fd.arena.deinit();
    // the document's own spelling, as a server may write its drive or case otherwise
    for (self.docs.items) |d| if (samePath(d.path, fd.path)) {
        fd.path = try a.dupe(u8, d.path);
        break;
    };
    var list: std.ArrayList(types.Diagnostic) = try .initCapacity(a, p.diagnostics.len);
    for (p.diagnostics) |d| {
        const known = for (list.items) |o| {
            if (same(o, d)) break true;
        } else false;
        if (!known) list.appendAssumeCapacity(try copyOf(a, d));
    }
    fd.list = list.items;
    for (self.diagnostics.items, 0..) |*old, i| if (std.mem.eql(u8, old.path, fd.path)) {
        old.arena.deinit();
        self.diagnostics_version += 1;
        if (fd.list.len > 0) {
            old.* = fd;
        } else {
            fd.arena.deinit();
            _ = self.diagnostics.orderedRemove(i);
        }
        return;
    };
    // a file without diagnostics is not listed
    if (fd.list.len == 0) return fd.arena.deinit();
    try self.diagnostics.append(self.gpa, fd);
    self.diagnostics_version += 1;
}

fn same(a: types.Diagnostic, b: types.Diagnostic) bool {
    return std.meta.eql(a.range, b.range) and a.severity == b.severity and std.mem.eql(u8, a.message, b.message) and std.mem.eql(u8, a.source orelse "", b.source orelse "");
}

fn copyOf(a: Allocator, d: types.Diagnostic) Allocator.Error!types.Diagnostic {
    var out = d;
    out.message = try a.dupe(u8, d.message);
    if (d.source) |s| out.source = try a.dupe(u8, s);
    if (d.code) |c| switch (c) {
        .number => {},
        .string => |s| out.code = .{ .string = try a.dupe(u8, s) },
    };
    if (d.relatedInformation) |list| {
        const copy = try a.alloc(types.Related, list.len);
        for (copy, list) |*o, r| o.* = .{ .location = .{ .uri = try a.dupe(u8, r.location.uri), .range = r.location.range }, .message = try a.dupe(u8, r.message) };
        out.relatedInformation = copy;
    }
    return out;
}

/// The diagnostics as problems, appended to `out` in `arena`: 1-based
/// lines and byte columns, in the text the server was sent; information
/// and hints are notes, and one without a severity an error.
pub fn appendProblems(self: *const Server, arena: Allocator, out: *std.ArrayList(Problem)) Allocator.Error!void {
    for (self.diagnostics.items) |f| {
        const text = textOf(self, f.path);
        for (f.list) |d| {
            var p = placed(text, d.range);
            p.path = try arena.dupe(u8, f.path);
            p.severity = switch (d.severity orelse .@"error") {
                .@"error" => .@"error",
                .warning => .warning,
                .information, .hint => .note,
            };
            p.message = try oneLine(arena, d.message);
            const tidy = analysis.sourceName(.clang_tidy);
            if (std.mem.eql(u8, d.source orelse "", tidy)) {
                p.source = tidy;
                if (d.code) |c| if (c == .string) {
                    p.message = try arena.print("{s} [{s}]", .{ p.message, c.string });
                };
            }
            try out.append(arena, p);
            for (d.relatedInformation orelse &.{}) |r| {
                const path = try types.pathFromUri(arena, r.location.uri) orelse continue;
                var n = placed(textOf(self, path), r.location.range);
                n.path = path;
                n.severity = .note;
                n.message = try oneLine(arena, r.message);
                try out.append(arena, n);
            }
        }
    }
}

/// The text of `path` as the server has it; null where it is not open.
fn textOf(self: *const Server, path: []const u8) ?[]const u8 {
    for (self.docs.items) |d| if (samePath(d.path, path)) return d.text;
    return null;
}

/// A problem at `range`, its columns in bytes where the text is known,
/// with its end where it ends on the line it starts on.
fn placed(text: ?[]const u8, range: types.Range) Problem {
    const at = range.start;
    const end = range.end;
    const line = if (text) |t| lineOf(t, at.line) else "";
    const column = if (text != null) types.byteColumn(line, at.character) else at.character;
    const end_column: u32 = if (end.line != at.line or end.character <= at.character) 0 else if (text != null)
        std.math.lossyCast(u32, types.byteColumn(line, end.character)) +| 1
    else
        end.character +| 1;
    return .{ .path = "", .line = at.line +| 1, .column = std.math.lossyCast(u32, column) +| 1, .end_column = end_column, .severity = .note, .message = "" };
}

/// Line `n` of `text`, without its break; empty past the end.
fn lineOf(text: []const u8, n: u32) []const u8 {
    var it = std.mem.splitScalar(u8, text, '\n');
    var i: u32 = 0;
    while (it.next()) |line| : (i += 1) if (i == n) return line;
    return "";
}

/// `message` with its lines after one another, a space between.
fn oneLine(arena: Allocator, message: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var it = std.mem.tokenizeAny(u8, message, "\r\n");
    while (it.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (line.len == 0) continue;
        if (out.items.len != 0) try out.append(arena, ' ');
        try out.appendSlice(arena, line);
    }
    return out.items;
}
