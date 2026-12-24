//! A language server for the tests, built by `zig build test`: it keeps
//! each document's text from `didOpen` and every change of `didChange`,
//! and publishes a diagnostic for each line of it that holds `bad` (an
//! error at the word) or `odd` (a warning), and one for `tidy`, given
//! twice, with a message of several lines, a check's name and a place, and
//! one for `stale`, where the document's first text had it, as ZLS gives its
//! build's of the text saved; so that a client that sends a
//! wrong change sees wrong diagnostics. It answers `initialize` (with
//! incremental changes) and `shutdown`, logs a message when it starts,
//! then its arguments and its initialization options,
//! asks the client for its configuration once, and exits at `exit`; it
//! answers completion, hover, signature help, semantic tokens, formatting
//! and code actions (`fake_features.zig`), and navigation
//! (`fake_navigation.zig`); it runs the code actions' commands by asking the
//! client to make their edits (`workspace/applyEdit`), and answers the
//! command once the client said whether they were made.

const std = @import("std");
const lsp = @import("rstd").lsp;
const apply = @import("apply.zig").apply;
const fake_features = @import("fake_features.zig");
const fake_navigation = @import("fake_navigation.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Value = std.json.Value;
const jsonrpc = lsp.jsonrpc;

const Server = struct {
    gpa: Allocator,
    io: Io,
    out: Io.File,
    docs: std.StringArrayHashMapUnmanaged([]u8) = .empty,
    /// Where the last document opened had `stale`.
    stale: ?lsp.types.Range = null,
    /// The command run, while the client makes its edits.
    command: ?i64 = null,
    /// Its arguments, after its program.
    args: []const []const u8 = &.{},

    fn send(self: *Server, body: []const u8) !void {
        defer self.gpa.free(body);
        const framed = try lsp.base.frame(self.gpa, body);
        defer self.gpa.free(framed);
        try self.out.writeStreamingAll(self.io, framed);
    }

    /// The diagnostics of `uri`'s text.
    fn publish(self: *Server, uri: []const u8) !void {
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        const a = arena.allocator();
        var list: std.ArrayList(lsp.types.Diagnostic) = .empty;
        if (self.docs.get(uri)) |text| {
            if (self.stale) |r| try list.append(a, .{ .range = r, .severity = .@"error", .message = "stale", .source = "fake" });
            var lines = std.mem.splitScalar(u8, text, '\n');
            var n: u32 = 0;
            while (lines.next()) |line| : (n += 1) {
                for ([_]struct { []const u8, lsp.types.Severity }{ .{ "bad", .@"error" }, .{ "odd", .warning } }) |w| {
                    const at = std.mem.find(u8, line, w[0]) orelse continue;
                    const c = lsp.types.utf16Length(line[0..at]);
                    try list.append(a, .{
                        .range = .{ .start = .{ .line = n, .character = c }, .end = .{ .line = n, .character = c + 3 } },
                        .severity = w[1],
                        .message = try a.print("{s} on line {d}", .{ w[0], n + 1 }),
                        .source = "fake",
                    });
                }
                if (std.mem.find(u8, line, "tidy") != null) {
                    const d: lsp.types.Diagnostic = .{
                        .range = .{ .start = .{ .line = n, .character = 0 }, .end = .{ .line = n, .character = 4 } },
                        .severity = .warning,
                        .message = "untidy\n\n  (fix available)",
                        .source = "clang-tidy",
                        .code = .{ .string = "a-check" },
                        .relatedInformation = try a.dupe(lsp.types.Related, &.{.{ .location = .{ .uri = uri, .range = .{ .start = .{ .line = 0, .character = 1 }, .end = .{ .line = 0, .character = 2 } } }, .message = "from here" }}),
                    };
                    try list.appendSlice(a, &.{ d, d });
                }
            }
        }
        try self.send(try jsonrpc.notification(self.gpa, "textDocument/publishDiagnostics", .{ .uri = uri, .diagnostics = list.items }));
    }

    /// Handles one message; false at `exit`.
    fn handle(self: *Server, body: []const u8) !bool {
        var arena: std.heap.ArenaAllocator = .init(self.gpa);
        defer arena.deinit();
        const msg = try jsonrpc.parse(arena.allocator(), body);
        switch (msg) {
            .response => |r| {
                // the client's answer to the edits of the command run
                const id = self.command orelse return true;
                self.command = null;
                const ok = if (r.result) |v| if (field(v, "applied")) |b| b == .bool and b.bool else false else false;
                if (ok) try self.send(try jsonrpc.response(self.gpa, .{ .number = id }, null)) else try self.send(try jsonrpc.errorResponse(self.gpa, .{ .number = id }, -32803, "the edits were not made"));
            },
            .request => |r| {
                if (std.mem.eql(u8, r.method, "initialize")) {
                    try self.send(try jsonrpc.response(self.gpa, r.id, .{ .capabilities = fake_features.capabilities, .serverInfo = .{ .name = "fake" } }));
                    try self.send(try jsonrpc.notification(self.gpa, "window/logMessage", .{ .type = 3, .message = "fake server started" }));
                    try self.logStart(arena.allocator(), r.params);
                    try self.send(try jsonrpc.request(self.gpa, .{ .string = "config-1" }, "workspace/configuration", .{ .items = &[_]struct { section: []const u8 }{.{ .section = "fake" }} }));
                } else if (std.mem.eql(u8, r.method, "shutdown")) {
                    try self.send(try jsonrpc.response(self.gpa, r.id, null));
                } else if (std.mem.eql(u8, r.method, "workspace/executeCommand")) {
                    try self.execute(r.id, r.params orelse .null);
                } else if (try self.feature(arena.allocator(), r.method, r.params)) |raw| {
                    try self.respondRaw(r.id, raw);
                } else {
                    try self.send(try jsonrpc.errorResponse(self.gpa, r.id, jsonrpc.method_not_found, r.method));
                }
            },
            .notification => |n| {
                if (std.mem.eql(u8, n.method, "exit")) return false;
                const params = n.params orelse return true;
                const doc = field(params, "textDocument") orelse return true;
                const uri = str(field(doc, "uri") orelse return true) orelse return true;
                if (std.mem.eql(u8, n.method, "textDocument/didOpen")) {
                    const text = str(field(doc, "text") orelse return true) orelse return true;
                    try self.put(uri, try self.gpa.dupe(u8, text));
                    self.stale = if (std.mem.find(u8, text, "stale")) |at| .{ .start = lsp.types.positionOf(text, at), .end = lsp.types.positionOf(text, at + 5) } else null;
                } else if (std.mem.eql(u8, n.method, "textDocument/didChange")) {
                    const changes = switch (field(params, "contentChanges") orelse return true) {
                        .array => |l| l.items,
                        else => return true,
                    };
                    for (changes) |c| {
                        const old = self.docs.get(uri) orelse return true;
                        const parsed = try std.json.parseFromValueLeaky(lsp.types.ContentChange, arena.allocator(), c, .{ .ignore_unknown_fields = true });
                        try self.put(uri, try apply(self.gpa, old, parsed));
                    }
                } else if (std.mem.eql(u8, n.method, "textDocument/didSave")) {
                    const text = str(field(params, "text") orelse .null) orelse "";
                    const same = std.mem.eql(u8, text, self.docs.get(uri) orelse return true);
                    return self.logged(try arena.allocator().print("saved {s}: {s}", .{ std.Io.Dir.path.basenamePosix(uri), if (same) "its text" else "another text" }));
                } else if (std.mem.eql(u8, n.method, "textDocument/didClose")) {
                    if (self.docs.fetchSwapRemove(uri)) |kv| {
                        self.gpa.free(kv.key);
                        self.gpa.free(kv.value);
                    }
                } else return true;
                try self.publish(uri);
            },
        }
        return true;
    }

    fn logged(self: *Server, message: []const u8) !bool {
        try self.send(try jsonrpc.notification(self.gpa, "window/logMessage", .{ .type = 3, .message = message }));
        return true;
    }

    /// Logs the arguments it was started with and the options `initialize`
    /// gave, for the tests to read.
    fn logStart(self: *Server, arena: Allocator, params: ?Value) !void {
        const args = try std.mem.join(arena, " ", self.args);
        try self.send(try jsonrpc.notification(self.gpa, "window/logMessage", .{ .type = 3, .message = try arena.print("arguments: {s}", .{args}) }));
        const options = if (params) |p| field(p, "initializationOptions") orelse .null else .null;
        const text = try std.json.Stringify.valueAlloc(arena, options, .{});
        try self.send(try jsonrpc.notification(self.gpa, "window/logMessage", .{ .type = 3, .message = try arena.print("options: {s}", .{text}) }));
    }

    /// The result of a request for a language feature, as JSON text in
    /// `arena`; null for a method that is none.
    fn feature(self: *Server, arena: Allocator, method: []const u8, params: ?Value) !?[]const u8 {
        const answers = [_]struct { []const u8, *const fn (Allocator, []const u8, lsp.types.Position) Allocator.Error![]const u8 }{
            .{ "textDocument/completion", fake_features.completion },
            .{ "textDocument/hover", fake_features.hover },
            .{ "textDocument/signatureHelp", fake_features.signatureHelp },
        };
        if (std.mem.eql(u8, method, "textDocument/formatting") or std.mem.eql(u8, method, "textDocument/rangeFormatting")) {
            const p = params orelse return "null";
            const uri = str(field(field(p, "textDocument") orelse return "null", "uri") orelse return "null") orelse return "null";
            const r: ?lsp.types.Range = if (field(p, "range")) |v| lsp.types.range(v) catch null else null;
            return try fake_features.formatting(arena, self.docs.get(uri) orelse return "null", if (r) |x| x.start.line else 0, if (r) |x| x.end.line else std.math.maxInt(u32));
        }
        if (std.mem.eql(u8, method, "textDocument/codeAction")) {
            const p = params orelse return "null";
            const uri = str(field(field(p, "textDocument") orelse return "null", "uri") orelse return "null") orelse return "null";
            const problems = field(field(p, "context") orelse return "null", "diagnostics") orelse return "null";
            return try fake_features.codeActions(arena, uri, if (problems == .array) problems.array.items else &.{});
        }
        if (params) |p| {
            const uri = if (field(p, "textDocument")) |d| str(field(d, "uri") orelse .null) orelse "" else "";
            const position = if (field(p, "position")) |v| lsp.types.position(v) catch null else null;
            const new_name = if (field(p, "newName")) |v| str(v) orelse "" else "";
            const query = if (field(p, "query")) |v| str(v) orelse "" else "";
            if (try fake_navigation.answer(arena, self.io, &self.docs, method, uri, position, new_name, query)) |raw| return raw;
        }
        if (std.mem.eql(u8, method, "textDocument/semanticTokens/full")) {
            const p = params orelse return "null";
            const uri = str(field(field(p, "textDocument") orelse return "null", "uri") orelse return "null") orelse return "null";
            return try fake_features.semanticTokens(arena, self.docs.get(uri) orelse return "null");
        }
        for (answers) |a| {
            if (!std.mem.eql(u8, method, a[0])) continue;
            const p = params orelse return "null";
            const uri = str(field(field(p, "textDocument") orelse return "null", "uri") orelse return "null") orelse return "null";
            const text = self.docs.get(uri) orelse return "null";
            return try a[1](arena, text, try lsp.types.position(field(p, "position") orelse return "null"));
        }
        return null;
    }

    /// Runs the command `params` names: asks the client to make its edit,
    /// at the start of the document its first argument names; the command
    /// is answered with the client's answer.
    fn execute(self: *Server, id: jsonrpc.Id, params: Value) !void {
        const name = str(field(params, "command") orelse .null) orelse "";
        const args = field(params, "arguments") orelse .null;
        const uri = if (args == .array and args.array.items.len != 0) str(args.array.items[0]) orelse "" else "";
        if (id != .number or uri.len == 0) return self.send(try jsonrpc.errorResponse(self.gpa, id, jsonrpc.method_not_found, name));
        const Edit = struct { range: lsp.types.Range, newText: []const u8 };
        const at: lsp.types.Position = .{ .line = 0, .character = 0 };
        const edits = [_]Edit{.{ .range = .{ .start = at, .end = at }, .newText = "// explained\n" }};
        if (std.mem.eql(u8, name, "fake.explain")) {
            const Change = struct { textDocument: struct { uri: []const u8, version: ?i64 = null }, edits: []const Edit };
            const changes = [_]Change{.{ .textDocument = .{ .uri = uri }, .edits = &edits }};
            try self.send(try jsonrpc.request(self.gpa, .{ .string = "edit-1" }, "workspace/applyEdit", .{ .label = "Explain", .edit = .{ .documentChanges = &changes } }));
        } else if (std.mem.eql(u8, name, "fake.broken")) {
            // edits whose ranges are not ranges
            try self.send(try jsonrpc.request(self.gpa, .{ .string = "edit-2" }, "workspace/applyEdit", .{ .edit = .{ .changes = .{ .x = 1 } } }));
        } else return self.send(try jsonrpc.errorResponse(self.gpa, id, jsonrpc.method_not_found, name));
        self.command = id.number;
    }

    /// Answers request `id` with `raw`, a result as JSON text.
    fn respondRaw(self: *Server, id: jsonrpc.Id, raw: []const u8) !void {
        const id_text = try std.json.Stringify.valueAlloc(self.gpa, id, .{});
        defer self.gpa.free(id_text);
        try self.send(try std.mem.concat(self.gpa, u8, &.{ "{\"jsonrpc\":\"2.0\",\"id\":", id_text, ",\"result\":", raw, "}" }));
    }

    fn put(self: *Server, uri: []const u8, text: []u8) !void {
        const gop = try self.docs.getOrPut(self.gpa, uri);
        if (gop.found_existing) {
            self.gpa.free(gop.value_ptr.*);
        } else gop.key_ptr.* = try self.gpa.dupe(u8, uri);
        gop.value_ptr.* = text;
    }
};

fn field(v: Value, name: []const u8) ?Value {
    return switch (v) {
        .object => |o| o.get(name),
        else => null,
    };
}

fn str(v: Value) ?[]const u8 {
    return switch (v) {
        .string => |s| s,
        else => null,
    };
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.gpa;
    const io = init.io;
    const argv = try init.minimal.args.toSlice(init.arena.allocator());
    var server: Server = .{ .gpa = gpa, .io = io, .out = Io.File.stdout(), .args = argv[1..] };
    defer {
        for (server.docs.keys(), server.docs.values()) |k, v| {
            gpa.free(k);
            gpa.free(v);
        }
        server.docs.deinit(gpa);
    }
    var reader: lsp.base.Reader = .{};
    defer reader.deinit(gpa);
    var buf: [4096]u8 = undefined;
    const in = Io.File.stdin();
    while (true) {
        const n = in.readStreaming(io, &.{&buf}) catch return 1;
        if (n == 0) return 1;
        try reader.feed(gpa, buf[0..n]);
        while (try reader.next()) |body| if (!try server.handle(body)) return 0;
    }
}
