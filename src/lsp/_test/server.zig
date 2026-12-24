//! Tests: a server's life and diagnostics, against the fake server that
//! `zig build test` builds.

const std = @import("std");
const build_options = @import("build_options");
const Server = @import("../Server.zig");
const lsp = @import("rstd").lsp;
const Problem = @import("../../project/problems.zig").Problem;

const testing = std.testing;
const Io = std.Io;

/// Polls `server` until `done` holds, for five seconds at most.
pub fn waitFor(server: *Server, ctx: anytype, comptime done: fn (@TypeOf(ctx), *Server) bool) !void {
    for (0..500) |_| {
        _ = try server.poll();
        if (done(ctx, server)) return;
        try server.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn running(_: void, s: *Server) bool {
    return s.state == .running;
}

/// Whether the diagnostics of `want.path` are `want.count` in number.
const Want = struct { path: []const u8, count: usize };

fn counted(want: Want, s: *Server) bool {
    for (s.diagnostics.items) |f| if (std.mem.eql(u8, f.path, want.path)) return f.list.len == want.count;
    return want.count == 0;
}

test "lsp server: life, changes and diagnostics" {
    const gpa = testing.allocator;
    const io = testing.io;
    const root = try std.process.currentPathAlloc(io, gpa);
    defer gpa.free(root);
    const path = try Io.Dir.path.join(gpa, &.{ root, "a b.zig" });
    defer gpa.free(path);

    const server = try Server.start(gpa, io, &.{build_options.fake_lsp_exe}, root, "zig", null, .{});
    defer server.finish();
    try waitFor(server, {}, running);
    try testing.expectEqual(.incremental, server.sync_kind);

    try testing.expect(server.wants(path, 1));
    try server.update(path, 1, "fine\nbad here\n");
    try testing.expect(!server.wants(path, 1));
    try waitFor(server, Want{ .path = path, .count = 1 }, counted);
    const first = server.diagnostics.items[0].list[0];
    try testing.expectEqualStrings("bad on line 2", first.message);
    try testing.expectEqual(1, first.range.start.line);

    // edits the server applies to its copy: what it reports shows they were right
    try server.update(path, 2, "fine\nbad here\nodd \u{1F600} bad\n");
    try waitFor(server, Want{ .path = path, .count = 3 }, counted);
    try server.update(path, 3, "fine\nodd \u{1F600} bad\n");
    try waitFor(server, Want{ .path = path, .count = 2 }, counted);
    for (server.diagnostics.items[0].list) |d| {
        try testing.expectEqual(1, d.range.start.line);
        // after the emoji, which is two UTF-16 units
        if (d.severity == .@"error") try testing.expectEqual(7, d.range.start.character);
    }

    // as problems: 1-based, the column in bytes
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var problems: std.ArrayList(Problem) = .empty;
    try server.appendProblems(arena.allocator(), &problems);
    try testing.expectEqual(2, problems.items.len);
    for (problems.items) |p| {
        try testing.expectEqualStrings(path, p.path);
        try testing.expectEqual(2, p.line);
        switch (p.severity) {
            .@"error" => try testing.expectEqual(10, p.column),
            .warning => try testing.expectEqual(1, p.column),
            .note => return error.TestUnexpectedNote,
        }
    }

    // the same text at a new version sends nothing
    const version = server.diagnostics_version;
    try server.update(path, 4, "fine\nodd \u{1F600} bad\n");
    for (0..10) |_| {
        _ = try server.poll();
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    try testing.expectEqual(version, server.diagnostics_version);

    try server.close(path);
    try testing.expectEqual(0, server.opened().len);
    try testing.expectEqual(0, server.diagnostics.items.len);

    // its log and its answer to the configuration it asked for
    try testing.expect(std.mem.find(u8, server.log.items, "fake server started") != null);
    try testing.expect(server.broken == null);

    // `shutdown`, then `exit` at its answer, which the server ends at
    try server.shutdown();
    try waitFor(server, {}, ended);
    const end = server.end orelse return error.TestExpectedEnd;
    try testing.expectEqual(Server.End{ .exited = 0 }, end);
}

fn savedOnce(_: void, s: *Server) bool {
    return std.mem.find(u8, s.log.items, "saved s.zig: its text") != null;
}

test "lsp server: a save told once, and a diagnostic's lines, check and places" {
    const gpa = testing.allocator;
    const io = testing.io;
    const root = try std.process.currentPathAlloc(io, gpa);
    defer gpa.free(root);
    const path = try Io.Dir.path.join(gpa, &.{ root, "s.zig" });
    defer gpa.free(path);
    const server = try Server.start(gpa, io, &.{build_options.fake_lsp_exe}, root, "zig", null, .{});
    defer server.finish();
    try waitFor(server, {}, running);
    try testing.expectEqual(.with_text, server.save_kind);

    try server.update(path, 1, "one\ntidy\n");
    try testing.expect(!try server.saved(path, 3));
    try waitFor(server, Want{ .path = path, .count = 1 }, counted);
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var problems: std.ArrayList(Problem) = .empty;
    try server.appendProblems(arena.allocator(), &problems);
    try testing.expectEqual(2, problems.items.len);
    try testing.expectEqualStrings("untidy (fix available) [a-check]", problems.items[0].message);
    try testing.expectEqualStrings("clang-tidy", problems.items[0].source);
    const note = problems.items[1];
    try testing.expectEqualStrings("from here", note.message);
    try testing.expectEqual(.note, note.severity);
    try testing.expectEqual(1, note.line);
    try testing.expectEqual(2, note.column);

    try testing.expect(try server.saved(path, 4));
    try testing.expect(!try server.saved(path, 4));
    try waitFor(server, {}, savedOnce);
}

fn answered(id: i64, s: *Server) bool {
    for (s.requests.list.items) |p| if (p.id == id) return p.answer != null;
    return false;
}

/// Asks `method` at `position` of `uri` and waits for the answer.
fn ask(server: *Server, method: []const u8, uri: []const u8, position: lsp.types.Position) !Server.Answer {
    return askWith(server, method, .{ .textDocument = .{ .uri = uri }, .position = position });
}

/// Asks `method` with `params` and waits for the answer.
fn askWith(server: *Server, method: []const u8, params: anytype) !Server.Answer {
    const id = (try server.request(method, params)) orelse return error.TestNotRunning;
    try waitFor(server, id, answered);
    return server.take(id) orelse error.TestExpectedAnswer;
}

test "lsp server: requests and their answers" {
    const gpa = testing.allocator;
    const io = testing.io;
    const root = try std.process.currentPathAlloc(io, gpa);
    defer gpa.free(root);
    const path = try Io.Dir.path.join(gpa, &.{ root, "f.zig" });
    defer gpa.free(path);

    const server = try Server.start(gpa, io, &.{build_options.fake_lsp_exe}, root, "zig", null, .{});
    defer server.finish();
    try waitFor(server, {}, running);
    // what it offers
    try testing.expect(lsp.features.provides(server.capabilities, "hoverProvider"));
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const triggers = try lsp.features.characters(a, server.capabilities, "signatureHelpProvider", "triggerCharacters");
    try testing.expectEqual(2, triggers.len);

    try server.update(path, 1, "const x = al;\nfoo(1, bar\n");
    const uri = server.opened()[0].uri;

    var c = try ask(server, "textDocument/completion", uri, .{ .line = 0, .character = 12 });
    defer c.deinit();
    const list = try lsp.features.completionList(c.arena.allocator(), c.result);
    try testing.expectEqual(3, list.items.len);
    const edit = list.items[0].edit orelse return error.TestExpectedEdit;
    try testing.expectEqual(10, edit.range.start.character);

    var h = try ask(server, "textDocument/hover", uri, .{ .line = 1, .character = 8 });
    defer h.deinit();
    const hover = (try lsp.features.hover(h.arena.allocator(), h.result)) orelse return error.TestExpectedHover;
    try testing.expectEqualStrings("word bar", hover.contents.value);

    var s = try ask(server, "textDocument/signatureHelp", uri, .{ .line = 1, .character = 10 });
    defer s.deinit();
    const help = (try lsp.features.signatureHelp(s.arena.allocator(), s.result)) orelse return error.TestExpectedHelp;
    const act = help.active() orelse return error.TestExpectedSignature;
    try testing.expectEqualStrings("foo(a: u8, b: u8)", act.signature.label);
    try testing.expectEqual(1, act.parameter orelse return error.TestExpectedParameter);

    // semantic tokens: `foo` before `(` a function
    const legend = (try lsp.tokens.legend(a, server.capabilities)) orelse return error.TestExpectedLegend;
    var t = try ask(server, "textDocument/semanticTokens/full", uri, .{ .line = 0, .character = 0 });
    defer t.deinit();
    const tokens = try lsp.tokens.decode(a, t.result);
    try testing.expectEqual(1, tokens.len);
    try testing.expectEqualStrings("function", legend.typeName(tokens[0].type));
    try testing.expectEqual(lsp.tokens.Token{ .line = 1, .start = 0, .length = 3, .type = 1, .modifiers = 0 }, tokens[0]);

    // navigation, in a document that declares `foo` and calls it
    const nav = lsp.navigation;
    try server.update(path, 2, "fn foo() void {}\nconst x = foo();\n");
    const at_call: lsp.types.Position = .{ .line = 1, .character = 11 };
    var d = try ask(server, "textDocument/definition", uri, at_call);
    defer d.deinit();
    const defs = try nav.locations(a, d.result);
    try testing.expectEqual(1, defs.len);
    try testing.expectEqual(lsp.types.Position{ .line = 0, .character = 3 }, defs[0].range.start);
    var r = try askWith(server, "textDocument/references", .{ .textDocument = .{ .uri = uri }, .position = at_call, .context = .{ .includeDeclaration = true } });
    defer r.deinit();
    try testing.expectEqual(2, (try nav.locations(a, r.result)).len);
    var n = try askWith(server, "textDocument/rename", .{ .textDocument = .{ .uri = uri }, .position = at_call, .newName = "bar" });
    defer n.deinit();
    const renamed = try nav.workspaceEdit(a, n.result);
    try testing.expectEqual(1, renamed.len);
    try testing.expectEqual(2, renamed[0].edits.len);
    try testing.expectEqualStrings("bar", renamed[0].edits[0].new_text);
    var o = try askWith(server, "textDocument/documentSymbol", .{ .textDocument = .{ .uri = uri } });
    defer o.deinit();
    const outline = try nav.symbols(a, o.result);
    try testing.expectEqual(2, outline.len);
    try testing.expectEqualStrings("foo", outline[0].name);
    try testing.expectEqual(nav.SymbolKind.function, outline[0].kind orelse return error.TestExpectedKind);
    var w = try askWith(server, "workspace/symbol", .{ .query = "fo" });
    defer w.deinit();
    const found = try nav.symbols(a, w.result);
    try testing.expectEqual(1, found.len);
    try testing.expectEqualStrings(uri, found[0].uri);

    // a method it does not have is an error; a request canceled is forgotten
    var e = try ask(server, "textDocument/unknown", uri, .{ .line = 0, .character = 0 });
    defer e.deinit();
    try testing.expect(e.failed);
    const id = (try server.request("textDocument/hover", .{ .textDocument = .{ .uri = uri }, .position = lsp.types.Position{ .line = 0, .character = 0 } })) orelse return error.TestNotRunning;
    try server.cancel(id);
    try testing.expect(!server.requests.has(id));
    for (0..10) |_| {
        _ = try server.poll();
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    try testing.expect(server.take(id) == null);
    try testing.expectEqual(0, server.requests.list.items.len);
}

fn ended(_: void, s: *Server) bool {
    return s.state == .ended;
}

test "lsp server: a server that cannot start" {
    const gpa = testing.allocator;
    const io = testing.io;
    const root = try std.process.currentPathAlloc(io, gpa);
    defer gpa.free(root);
    const server = try Server.start(gpa, io, &.{"riptide-no-such-server"}, root, "zig", null, .{});
    defer server.finish();
    try waitFor(server, {}, ended);
    const end = server.end orelse return error.TestExpectedEnd;
    try testing.expect(end == .failed);
    // nothing is sent to a server that is not there
    try server.update("x", 1, "text");
    try testing.expectEqual(0, server.opened().len);
}
