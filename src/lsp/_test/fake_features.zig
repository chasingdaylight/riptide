//! The fake server's language features, from a document's text: completion
//! (three fixed items, one with an edit over the word before the cursor),
//! hover (the word under the cursor), signature help (the call the
//! cursor is in, each call taking `a: u8` and `b: u8`), formatting (the
//! spaces at the lines' ends taken out, a tab that begins a line made four
//! spaces), code actions (a fix for each problem about `bad`, and two
//! commands where there is one).

const std = @import("std");
const lsp = @import("rstd").lsp;

const Allocator = std.mem.Allocator;
const Position = lsp.types.Position;
const Range = lsp.types.Range;
const Value = std.json.Value;

/// What the server offers.
pub const capabilities = .{
    .textDocumentSync = .{ .openClose = true, .change = 2, .save = .{ .includeText = true } },
    .completionProvider = .{ .triggerCharacters = &[_][]const u8{"."} },
    .hoverProvider = true,
    .signatureHelpProvider = .{ .triggerCharacters = &[_][]const u8{ "(", "," } },
    .semanticTokensProvider = .{
        .legend = .{ .tokenTypes = &[_][]const u8{ "type", "function" }, .tokenModifiers = &[_][]const u8{} },
        .full = true,
    },
    .definitionProvider = true,
    .declarationProvider = true,
    .referencesProvider = true,
    .renameProvider = true,
    .documentSymbolProvider = true,
    .workspaceSymbolProvider = true,
    .documentFormattingProvider = true,
    .documentRangeFormattingProvider = true,
    .codeActionProvider = true,
};

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

/// The range of the word around byte `at` of `text`, from its start to
/// `end`, its end or `at`.
fn wordAt(text: []const u8, at: usize, whole: bool) struct { start: usize, end: usize } {
    var a = at;
    while (a > 0 and isWord(text[a - 1])) a -= 1;
    var b = at;
    if (whole) while (b < text.len and isWord(text[b])) {
        b += 1;
    };
    return .{ .start = a, .end = b };
}

fn rangeOf(text: []const u8, a: usize, b: usize) Range {
    return .{ .start = lsp.types.positionOf(text, a), .end = lsp.types.positionOf(text, b) };
}

/// The answer to `textDocument/completion` at `p`.
pub fn completion(arena: Allocator, text: []const u8, p: Position) Allocator.Error![]const u8 {
    const at = lsp.types.offsetOf(text, p);
    const w = wordAt(text, at, false);
    const Edit = struct { range: Range, newText: []const u8 };
    const Item = struct { label: []const u8, kind: u8, detail: []const u8 = "", documentation: ?[]const u8 = null, textEdit: ?Edit = null };
    const items = [_]Item{
        .{ .label = "alpha", .kind = 3, .detail = "fn alpha(a: u8, b: u8) void", .documentation = "The first.", .textEdit = .{ .range = rangeOf(text, w.start, at), .newText = "alpha" } },
        .{ .label = "alphabet", .kind = 6, .detail = "const alphabet: []const u8" },
        .{ .label = "beta", .kind = 14 },
    };
    return std.json.Stringify.valueAlloc(arena, .{ .isIncomplete = false, .items = items }, .{ .emit_null_optional_fields = false });
}

/// The answer to `textDocument/hover` at `p`: the word there, or null.
pub fn hover(arena: Allocator, text: []const u8, p: Position) Allocator.Error![]const u8 {
    const w = wordAt(text, lsp.types.offsetOf(text, p), true);
    if (w.end == w.start) return "null";
    return std.json.Stringify.valueAlloc(arena, .{
        .contents = .{ .kind = "plaintext", .value = try arena.print("word {s}", .{text[w.start..w.end]}) },
        .range = rangeOf(text, w.start, w.end),
    }, .{});
}

/// The answer to `textDocument/signatureHelp` at `p`: the call whose
/// parenthesis is open before it on its line, or null.
pub fn signatureHelp(arena: Allocator, text: []const u8, p: Position) Allocator.Error![]const u8 {
    const at = lsp.types.offsetOf(text, p);
    const line_start = if (std.mem.findScalarLast(u8, text[0..at], '\n')) |n| n + 1 else 0;
    var depth: usize = 0;
    var commas: u32 = 0;
    var i = at;
    const open = while (i > line_start) {
        i -= 1;
        switch (text[i]) {
            ')' => depth += 1,
            '(' => if (depth == 0) break i else {
                depth -= 1;
            },
            ',' => if (depth == 0) {
                commas += 1;
            },
            else => {},
        }
    } else return "null";
    const name = wordAt(text, open, false);
    if (name.start == open) return "null";
    const label = try arena.print("{s}(a: u8, b: u8)", .{text[name.start..open]});
    const Param = struct { label: []const u8 };
    return std.json.Stringify.valueAlloc(arena, .{
        .signatures = &[_]struct { label: []const u8, parameters: []const Param }{.{ .label = label, .parameters = &.{ .{ .label = "a: u8" }, .{ .label = "b: u8" } } }},
        .activeSignature = 0,
        .activeParameter = commas,
    }, .{});
}

/// The answer to `textDocument/semanticTokens/full`: each word that begins
/// with a capital a type, and each word before `(` a function.
pub fn semanticTokens(arena: Allocator, text: []const u8) Allocator.Error![]const u8 {
    var data: std.ArrayList(u32) = .empty;
    var prev: Position = .{ .line = 0, .character = 0 };
    var i: usize = 0;
    while (i < text.len) {
        if (!isWord(text[i])) {
            i += 1;
            continue;
        }
        const w = wordAt(text, i, true);
        i = w.end;
        const kind: u32 = if (w.end < text.len and text[w.end] == '(') 1 else if (std.ascii.isUpper(text[w.start])) 0 else continue;
        const p = lsp.types.positionOf(text, w.start);
        const delta_line = p.line - prev.line;
        try data.appendSlice(arena, &.{ delta_line, if (delta_line == 0) p.character - prev.character else p.character, @intCast(w.end - w.start), kind, 0 });
        prev = p;
    }
    return std.json.Stringify.valueAlloc(arena, .{ .data = data.items }, .{});
}

/// The answer to `textDocument/formatting`, or to `rangeFormatting` for the
/// lines from `first` to `last`: the spaces at the lines' ends taken out,
/// and a tab that begins a line made four spaces.
pub fn formatting(arena: Allocator, text: []const u8, first: u32, last: u32) Allocator.Error![]const u8 {
    const Edit = struct { range: Range, newText: []const u8 };
    var edits: std.ArrayList(Edit) = .empty;
    var lines = std.mem.splitScalar(u8, text, '\n');
    var n: u32 = 0;
    var start: usize = 0;
    while (lines.next()) |line| : (n += 1) {
        defer start += line.len + 1;
        if (n < first or n > last) continue;
        const body = std.mem.trimEnd(u8, line, "\r");
        if (body.len != 0 and body[0] == '\t') try edits.append(arena, .{ .range = rangeOf(text, start, start + 1), .newText = "    " });
        const kept = std.mem.trimEnd(u8, body, " ");
        if (kept.len != body.len) try edits.append(arena, .{ .range = rangeOf(text, start + kept.len, start + body.len), .newText = "" });
    }
    return std.json.Stringify.valueAlloc(arena, edits.items, .{});
}

/// The answer to `textDocument/codeAction` for the document `uri`: for each
/// of the problems given that is about `bad`, a fix that puts `good` at its
/// range, preferred, and two that only run a command (`fake.explain`, whose
/// edit the server asks the client to make, and `fake.broken`, whose edit
/// cannot be read); and one that cannot be taken now, which a client
/// leaves out.
pub fn codeActions(arena: Allocator, uri: []const u8, problems: []const Value) Allocator.Error![]const u8 {
    const Edit = struct { range: Range, newText: []const u8 };
    const Doc = struct { textDocument: struct { uri: []const u8, version: ?i64 = null }, edits: []const Edit };
    const Fix = struct { title: []const u8, kind: []const u8 = "quickfix", isPreferred: bool = true, edit: struct { documentChanges: []const Doc } };
    var parts: std.ArrayList([]const u8) = .empty;
    var fixes: std.ArrayList([]const u8) = .empty;
    for (problems) |p| {
        const o = if (p == .object) p.object else continue;
        const message = o.get("message") orelse continue;
        if (message != .string or !std.mem.startsWith(u8, message.string, "bad")) continue;
        const r = lsp.types.range(o.get("range") orelse continue) catch continue;
        const edits = try arena.dupe(Edit, &.{.{ .range = r, .newText = "good" }});
        const fix: Fix = .{ .title = "Change bad to good", .edit = .{ .documentChanges = try arena.dupe(Doc, &.{.{ .textDocument = .{ .uri = uri }, .edits = edits }}) } };
        try fixes.append(arena, try std.json.Stringify.valueAlloc(arena, fix, .{}));
    }
    const Other = struct { title: []const u8, command: []const u8, arguments: []const []const u8 };
    const Disabled = struct { title: []const u8, kind: []const u8, disabled: struct { reason: []const u8 } };
    if (fixes.items.len != 0) for ([_][2][]const u8{ .{ "Explain", "fake.explain" }, .{ "Break", "fake.broken" } }) |c| {
        try parts.append(arena, try std.json.Stringify.valueAlloc(arena, Other{ .title = c[0], .command = c[1], .arguments = &.{uri} }, .{}));
    };
    // the fixes after the rest, which the client lists first
    try parts.appendSlice(arena, fixes.items);
    try parts.append(arena, try std.json.Stringify.valueAlloc(arena, Disabled{ .title = "Extract", .kind = "refactor.extract", .disabled = .{ .reason = "nothing selected" } }, .{}));
    return std.mem.concat(arena, u8, &.{ "[", try std.mem.join(arena, ",", parts.items), "]" });
}
