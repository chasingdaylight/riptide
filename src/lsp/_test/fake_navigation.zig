//! The fake server's navigation, from the documents' text: a name is
//! declared where `fn`, `const` or `var` comes before it, which is its
//! definition and its declaration; its references are every whole word of
//! its name, there and in the other Zig files of its folder, and a rename
//! changes them all; a document's
//! symbols are its declarations, and a workspace's those whose name holds
//! the query.

const std = @import("std");
const lsp = @import("rstd").lsp;

const Allocator = std.mem.Allocator;
const Position = lsp.types.Position;
const Range = lsp.types.Range;

/// The documents the server has, by URI.
pub const Docs = std.StringArrayHashMapUnmanaged([]u8);

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

fn rangeOf(text: []const u8, a: usize, b: usize) Range {
    return .{ .start = lsp.types.positionOf(text, a), .end = lsp.types.positionOf(text, b) };
}

/// The word at `p` of `text`, or "".
fn wordAt(text: []const u8, p: Position) []const u8 {
    const at = lsp.types.offsetOf(text, p);
    var a = at;
    while (a > 0 and isWord(text[a - 1])) a -= 1;
    var b = at;
    while (b < text.len and isWord(text[b])) b += 1;
    return text[a..b];
}

/// The starts of the whole words `word` in `text`.
fn occurrences(arena: Allocator, text: []const u8, word: []const u8) Allocator.Error![]const usize {
    var out: std.ArrayList(usize) = .empty;
    if (word.len == 0) return out.items;
    var from: usize = 0;
    while (std.mem.findPos(u8, text, from, word)) |i| : (from = i + word.len) {
        const before = i == 0 or !isWord(text[i - 1]);
        const after = i + word.len == text.len or !isWord(text[i + word.len]);
        if (before and after) try out.append(arena, i);
    }
    return out.items;
}

const Declaration = struct { name: []const u8, at: usize, kind: u8 };

/// The declarations of `text`, in its order.
fn declarations(arena: Allocator, text: []const u8) Allocator.Error![]const Declaration {
    var out: std.ArrayList(Declaration) = .empty;
    const keywords = [_]struct { []const u8, u8 }{ .{ "fn ", 12 }, .{ "const ", 13 }, .{ "var ", 13 } };
    for (keywords) |k| for (try occurrences(arena, text, std.mem.trimEnd(u8, k[0], " "))) |i| {
        const start = i + k[0].len;
        if (start > text.len or text[start - 1] != ' ') continue;
        var end = start;
        while (end < text.len and isWord(text[end])) end += 1;
        if (end > start) try out.append(arena, .{ .name = text[start..end], .at = start, .kind = k[1] });
    };
    std.mem.sort(Declaration, out.items, {}, struct {
        fn lt(_: void, x: Declaration, y: Declaration) bool {
            return x.at < y.at;
        }
    }.lt);
    return out.items;
}

/// The answer to `method` about `p` of the document `uri`, or null for a
/// method that is not navigation.
pub fn answer(arena: Allocator, io: std.Io, docs: *const Docs, method: []const u8, uri: []const u8, p: ?Position, new_name: []const u8, query: []const u8) Allocator.Error!?[]const u8 {
    const Location = struct { uri: []const u8, range: Range };
    if (std.mem.eql(u8, method, "workspace/symbol")) {
        const Info = struct { name: []const u8, kind: u8, location: Location };
        var out: std.ArrayList(Info) = .empty;
        var it = docs.iterator();
        while (it.next()) |e| for (try declarations(arena, e.value_ptr.*)) |d| {
            if (std.mem.find(u8, d.name, query) == null) continue;
            try out.append(arena, .{ .name = d.name, .kind = d.kind, .location = .{ .uri = e.key_ptr.*, .range = rangeOf(e.value_ptr.*, d.at, d.at + d.name.len) } });
        };
        return try std.json.Stringify.valueAlloc(arena, out.items, .{});
    }
    const text = docs.get(uri) orelse return "null";
    if (std.mem.eql(u8, method, "textDocument/documentSymbol")) {
        const Symbol = struct { name: []const u8, kind: u8, range: Range, selectionRange: Range };
        var out: std.ArrayList(Symbol) = .empty;
        for (try declarations(arena, text)) |d| {
            const r = rangeOf(text, d.at, d.at + d.name.len);
            try out.append(arena, .{ .name = d.name, .kind = d.kind, .range = r, .selectionRange = r });
        }
        return try std.json.Stringify.valueAlloc(arena, out.items, .{});
    }
    const word = wordAt(text, p orelse return "null");
    if (std.mem.eql(u8, method, "textDocument/definition") or std.mem.eql(u8, method, "textDocument/declaration")) {
        for (try declarations(arena, text)) |d| if (std.mem.eql(u8, d.name, word)) {
            return try std.json.Stringify.valueAlloc(arena, Location{ .uri = uri, .range = rangeOf(text, d.at, d.at + word.len) }, .{});
        };
        return "null";
    }
    if (std.mem.eql(u8, method, "textDocument/references")) {
        var out: std.ArrayList(Location) = .empty;
        for (try folder(arena, io, docs, uri)) |f| for (try occurrences(arena, f.text, word)) |i| {
            try out.append(arena, .{ .uri = f.uri, .range = rangeOf(f.text, i, i + word.len) });
        };
        return try std.json.Stringify.valueAlloc(arena, out.items, .{});
    }
    if (std.mem.eql(u8, method, "textDocument/rename")) return try rename(arena, io, docs, uri, word, new_name);
    return null;
}

const File = struct { uri: []const u8, text: []const u8 };

/// The document `uri` and the other Zig files of its folder, from the
/// server's text where it has them open and else from the disk, as a server
/// goes through its workspace.
fn folder(arena: Allocator, io: std.Io, docs: *const Docs, uri: []const u8) Allocator.Error![]const File {
    var uris: std.ArrayList([]const u8) = .empty;
    try uris.append(arena, uri);
    const path = (try lsp.types.pathFromUri(arena, uri)) orelse return &.{};
    const dir_path = std.Io.Dir.path.dirname(path) orelse ".";
    if (std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true })) |d| {
        var dir = d;
        defer dir.close(io);
        var it = dir.iterate();
        while (it.next(io) catch null) |e| {
            if (e.kind != .file or !std.mem.endsWith(u8, e.name, ".zig")) continue;
            const u = try lsp.types.fileUri(arena, try std.Io.Dir.path.join(arena, &.{ dir_path, e.name }));
            if (!std.mem.eql(u8, u, uri)) try uris.append(arena, u);
        }
    } else |_| {}
    var out: std.ArrayList(File) = .empty;
    for (uris.items) |u| {
        const text = docs.get(u) orelse disk: {
            const p = (try lsp.types.pathFromUri(arena, u)) orelse continue;
            break :disk std.Io.Dir.cwd().readFileAlloc(io, p, arena, .limited(1 << 20)) catch continue;
        };
        try out.append(arena, .{ .uri = u, .text = text });
    }
    return out.items;
}

/// A rename of `word` to `new_name` in the files of `uri`'s folder.
fn rename(arena: Allocator, io: std.Io, docs: *const Docs, uri: []const u8, word: []const u8, new_name: []const u8) Allocator.Error![]const u8 {
    const Edit = struct { range: Range, newText: []const u8 };
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(arena, "{\"changes\":{");
    var first = true;
    for (try folder(arena, io, docs, uri)) |f| {
        const found = try occurrences(arena, f.text, word);
        if (found.len == 0) continue;
        const edits = try arena.alloc(Edit, found.len);
        for (found, edits) |i, *e| e.* = .{ .range = rangeOf(f.text, i, i + word.len), .newText = new_name };
        if (!first) try out.append(arena, ',');
        first = false;
        try out.print(arena, "{s}:{s}", .{ try std.json.Stringify.valueAlloc(arena, f.uri, .{}), try std.json.Stringify.valueAlloc(arena, edits, .{}) });
    }
    try out.appendSlice(arena, "}}");
    return out.items;
}
