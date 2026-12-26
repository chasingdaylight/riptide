//! A language server, run as a child process (`project.Process`) with its
//! standard input and output piped: the protocol's life (`initialize`,
//! `initialized`, `shutdown`, `exit`), the documents it is given
//! (`didOpen`, `didChange` with the change since the last as one
//! replacement or the whole text as the server asks, `didSave` where it
//! asks for it, `didClose`), and the diagnostics it publishes
//! (`diagnostics.zig`). Its messages are read on the process's thread
//! and handled by the thread that calls `poll`; what it writes to standard
//! error, and the messages it logs, are kept in `log`. Requests the server
//! makes are answered (`answers.zig`): an empty configuration, null for the
//! rest a client may be asked (`window/workDoneProgress/create`,
//! `client/registerCapability`), and its edits (`workspace/applyEdit`)
//! wait in `asked` for the caller to make them and answer (`answerEdit`).

const std = @import("std");
const lsp = @import("rstd").lsp;
const Process = @import("../project/Process.zig");
const sync = @import("sync.zig");
const diagnostics_mod = @import("diagnostics.zig");
const Move = @import("Move.zig");
const Requests = @import("Requests.zig");
const answers = @import("answers.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Value = std.json.Value;
const jsonrpc = lsp.jsonrpc;
const types = lsp.types;

const Server = @This();

pub const State = enum { initializing, running, shutting_down, ended };
pub const End = Process.End;
pub const Answer = Requests.Answer;
pub const FileDiagnostics = diagnostics_mod.FileDiagnostics;

/// The most of `log` kept; past it, its older half is dropped.
pub const max_log = 1 << 20;

/// A document the server has open.
pub const Doc = struct {
    path: []u8,
    uri: []u8,
    version: i64 = 1,
    /// The caller's version of the text sent last.
    seen: u64,
    /// The text the server has.
    text: []u8,
    /// The caller's count of its saves; null until it is given.
    saves: ?u64 = null,
    /// What changed it since it was saved.
    since_save: std.ArrayList(Move) = .empty,
};

/// Edits the server asks the client to make (`workspace/applyEdit`), in
/// their own arena.
pub const EditAsked = struct {
    arena: std.heap.ArenaAllocator,
    id: jsonrpc.Id,
    /// What the server calls them; empty where it does not say.
    label: []const u8,
    edits: []const lsp.navigation.FileEdits,

    pub fn deinit(self: *EditAsked) void {
        self.arena.deinit();
    }
};

gpa: Allocator,
io: Io,
process: *Process,
reader: lsp.base.Reader = .{},
output: std.ArrayList(u8) = .empty,
state: State = .initializing,
next_id: i64 = 1,
initialize_id: i64 = 0,
shutdown_id: ?i64 = null,
sync_kind: types.SyncKind = .incremental,
save_kind: types.SaveKind = .none,
/// The language's ID for `didOpen`: `zig`, `c`.
language_id: []const u8,
docs: std.ArrayList(Doc) = .empty,
diagnostics: std.ArrayList(FileDiagnostics) = .empty,
/// Counts the changes of `diagnostics`.
diagnostics_version: u64 = 0,
/// Counts the changes of the texts, which move the diagnostics.
moves: u64 = 0,
/// What the server wrote to standard error, the messages it logged, and
/// those of its messages passed over; the last `max_log` bytes at most.
log: std.ArrayList(u8) = .empty,
/// How many of the log's first bytes were dropped.
log_dropped: u64 = 0,
/// How the process ended, once it has.
end: ?End = null,
/// The name of the error that kept its output from being read, which ended it.
broken: ?[]const u8 = null,
/// The client's requests that wait for their answers.
requests: Requests = .{},
/// What the server offers (`InitializeResult.capabilities`), in
/// `caps_arena`, once it initialized.
capabilities: Value = .null,
caps_arena: ?std.heap.ArenaAllocator = null,
/// The server's edits not yet taken (`takeEdit`).
asked: std.ArrayList(EditAsked) = .empty,

/// Starts `argv` in the folder `root`, which is absolute, and asks it to
/// initialize for that folder, as a server of `language_id`, with
/// `init_options` (`initializationOptions`; null for none).
pub fn start(gpa: Allocator, io: Io, argv: []const []const u8, root: []const u8, language_id: []const u8, init_options: ?Value, options: Process.Options) (Allocator.Error || std.Thread.SpawnError)!*Server {
    var o = options;
    o.cwd = root;
    o.input = true;
    o.split_errors = true;
    const self = try gpa.create(Server);
    errdefer gpa.destroy(self);
    self.* = .{ .gpa = gpa, .io = io, .process = try Process.start(gpa, io, argv, o), .language_id = language_id };
    errdefer self.process.finish();
    const root_uri = try types.fileUri(gpa, root);
    defer gpa.free(root_uri);
    self.initialize_id = self.nextId();
    const Folder = struct { uri: []const u8, name: []const u8 };
    try self.send(try jsonrpc.request(gpa, .{ .number = self.initialize_id }, "initialize", .{
        .processId = null,
        .clientInfo = .{ .name = "RIPTIDE" },
        .rootUri = root_uri,
        .rootPath = root,
        .workspaceFolders = &[_]Folder{.{ .uri = root_uri, .name = Io.Dir.path.basename(root) }},
        .initializationOptions = init_options,
        .capabilities = .{
            .textDocument = .{
                .synchronization = .{ .dynamicRegistration = false, .didSave = true },
                .publishDiagnostics = .{ .relatedInformation = true },
                .completion = .{ .completionItem = .{ .snippetSupport = false, .documentationFormat = plain } },
                .hover = .{ .contentFormat = plain },
                .signatureHelp = .{ .signatureInformation = .{ .documentationFormat = plain, .parameterInformation = .{ .labelOffsetSupport = true }, .activeParameterSupport = true } },
                .semanticTokens = .{
                    .requests = .{ .full = true },
                    .tokenTypes = &lsp.tokens.standard_types,
                    .tokenModifiers = &lsp.tokens.standard_modifiers,
                    .formats = &[_][]const u8{"relative"},
                    .overlappingTokenSupport = false,
                    .multilineTokenSupport = false,
                },
                .definition = .{ .linkSupport = true },
                .declaration = .{ .linkSupport = true },
                .references = .{ .dynamicRegistration = false },
                .rename = .{ .prepareSupport = false },
                .documentSymbol = .{ .hierarchicalDocumentSymbolSupport = true },
                .formatting = .{ .dynamicRegistration = false },
                .rangeFormatting = .{ .dynamicRegistration = false },
                .codeAction = .{
                    .codeActionLiteralSupport = .{ .codeActionKind = .{ .valueSet = &[_][]const u8{ "quickfix", "refactor", "refactor.extract", "refactor.inline", "refactor.rewrite", "source", "source.organizeImports" } } },
                    .isPreferredSupport = true,
                    .disabledSupport = true,
                },
            },
            .workspace = .{
                .symbol = .{ .dynamicRegistration = false },
                .workspaceEdit = .{ .documentChanges = true },
                .applyEdit = true,
                .executeCommand = .{ .dynamicRegistration = false },
            },
            .general = .{ .positionEncodings = &[_][]const u8{"utf-16"} },
        },
    }));
    return self;
}

/// The text formats the client shows: plain text alone.
const plain: []const []const u8 = &.{"plaintext"};

fn nextId(self: *Server) i64 {
    defer self.next_id += 1;
    return self.next_id;
}

/// Writes the body `body`, which it frees, to the server.
pub fn send(self: *Server, body: []u8) Allocator.Error!void {
    defer self.gpa.free(body);
    const framed = try lsp.base.frame(self.gpa, body);
    defer self.gpa.free(framed);
    try self.process.write(framed);
}

/// Shuts the server down as the protocol asks, waiting two seconds at
/// most, then ends the process and frees it all.
pub fn finish(self: *Server) void {
    if (self.state == .running or self.state == .initializing) self.shutdown() catch {};
    // the answer to `shutdown`, then the process's end after `exit`
    for (0..100) |_| {
        if (self.state == .ended) break;
        _ = self.poll() catch break;
        self.io.sleep(.fromMilliseconds(20), .awake) catch {};
    }
    self.process.finish();
    self.letGo();
}

/// A server whose `process` an earlier interface started for
/// `language_id`; what was agreed with it is to be set (#787).
pub fn adopt(gpa: Allocator, io: Io, process: *Process, language_id: []const u8) Allocator.Error!*Server {
    const self = try gpa.create(Server);
    self.* = .{ .gpa = gpa, .io = io, .process = process, .language_id = language_id };
    return self;
}

/// Memory that lasts as long as the server.
pub fn lasting(self: *Server) Allocator {
    if (self.caps_arena == null) self.caps_arena = .init(self.gpa);
    // zwanzig-disable-next-line optional-unwrap -- made just above
    return self.caps_arena.?.allocator();
}

/// Frees it all but the process, which another has.
pub fn letGo(self: *Server) void {
    const gpa = self.gpa;
    for (self.docs.items) |*d| freeDoc(gpa, d);
    self.docs.deinit(gpa);
    for (self.diagnostics.items) |*f| f.arena.deinit();
    self.diagnostics.deinit(gpa);
    self.reader.deinit(gpa);
    self.output.deinit(gpa);
    self.log.deinit(gpa);
    self.requests.deinit(gpa);
    if (self.caps_arena) |*a| a.deinit();
    for (self.asked.items) |*e| e.deinit();
    self.asked.deinit(gpa);
    gpa.destroy(self);
}

fn freeDoc(gpa: Allocator, d: *Doc) void {
    d.since_save.deinit(gpa);
    gpa.free(d.path);
    gpa.free(d.uri);
    gpa.free(d.text);
}

/// Asks the server to shut down; `exit` follows its answer.
pub fn shutdown(self: *Server) Allocator.Error!void {
    if (self.state == .shutting_down or self.state == .ended) return;
    const id = self.nextId();
    self.shutdown_id = id;
    self.state = .shutting_down;
    try self.send(try jsonrpc.request(self.gpa, .{ .number = id }, "shutdown", null));
}

/// Asks the server `method` with `params`: the ID to take its answer by,
/// or null while it does not run.
pub fn request(self: *Server, method: []const u8, params: anytype) Allocator.Error!?i64 {
    if (self.state != .running) return null;
    const id = self.nextId();
    try self.requests.add(self.gpa, id);
    try self.send(try jsonrpc.request(self.gpa, .{ .number = id }, method, params));
    return id;
}

/// The answer to request `id`, once it came; the caller owns it.
pub fn take(self: *Server, id: i64) ?Answer {
    return self.requests.take(id);
}

/// Forgets request `id`, telling the server when it still waits that its
/// answer is no longer wanted.
pub fn cancel(self: *Server, id: i64) Allocator.Error!void {
    if (self.requests.drop(id) and self.state == .running) try self.send(try jsonrpc.notification(self.gpa, "$/cancelRequest", .{ .id = id }));
}

/// Handles what the server sent since the last call; true when its
/// diagnostics or its state changed, or an answer came.
pub fn poll(self: *Server) Allocator.Error!bool {
    const before = .{ self.diagnostics_version, self.state, self.requests.answered };
    try self.process.takeErrors(self.gpa, &self.log);
    self.output.clearRetainingCapacity();
    const end = try self.process.take(self.gpa, &self.output);
    if (self.broken == null) {
        try self.reader.feed(self.gpa, self.output.items);
        while (true) {
            // what is not framed cannot be read past: the server is ended
            const body = (self.reader.next() catch |err| {
                self.broken = @errorName(err);
                self.process.stop();
                break;
            }) orelse break;
            // a message that cannot be read is passed over
            self.handle(body) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => try self.log.print(self.gpa, "RIPTIDE: a message passed over: {t}\n", .{err}),
            };
        }
    }
    if (end) |e| {
        self.end = e;
        self.state = .ended;
    }
    if (self.log.items.len > max_log) {
        const keep = self.log.items[self.log.items.len - max_log / 2 ..];
        self.log_dropped += self.log.items.len - keep.len;
        std.mem.copyForwards(u8, self.log.items[0..keep.len], keep);
        self.log.shrinkRetainingCapacity(keep.len);
    }
    return before[0] != self.diagnostics_version or before[1] != self.state or before[2] != self.requests.answered;
}

const HandleError = Allocator.Error || jsonrpc.ParseError || types.ReadError;

fn handle(self: *Server, body: []const u8) HandleError!void {
    var arena_state: std.heap.ArenaAllocator = .init(self.gpa);
    // the arena of an answer, or of the capabilities, is kept
    var kept = false;
    defer if (!kept) arena_state.deinit();
    const arena = arena_state.allocator();
    switch (try jsonrpc.parse(arena, body)) {
        .response => |r| {
            const id = r.id orelse return;
            if (id.eql(.{ .number = self.initialize_id }) and self.state == .initializing) {
                if (r.result) |res| {
                    self.sync_kind = types.syncKind(res);
                    self.save_kind = types.saveKind(res);
                    if (res == .object) if (res.object.get("capabilities")) |caps| {
                        self.capabilities = caps;
                        self.caps_arena = arena_state;
                        kept = true;
                    };
                }
                self.state = .running;
                try self.send(try jsonrpc.notification(self.gpa, "initialized", jsonrpc.empty));
            } else if (self.shutdown_id != null and id.eql(.{ .number = self.shutdown_id orelse 0 })) {
                try self.send(try jsonrpc.notification(self.gpa, "exit", null));
            } else if (id == .number) {
                const result: Value = if (r.err != null) .null else r.result orelse .null;
                kept = self.requests.answer(id.number, .{ .arena = arena_state, .result = result, .failed = r.err != null });
            }
        },
        .request => |r| kept = try answers.answer(self, &arena_state, r.id, r.method, r.params),
        .notification => |n| {
            if (std.mem.eql(u8, n.method, "textDocument/publishDiagnostics")) {
                const p = try types.publishDiagnostics(arena, n.params orelse return error.BadParams);
                try diagnostics_mod.keep(self, p);
            } else if (std.mem.eql(u8, n.method, "window/logMessage") or std.mem.eql(u8, n.method, "window/showMessage")) {
                const params = n.params orelse return;
                const msg = switch (params) {
                    .object => |o| if (o.get("message")) |m| switch (m) {
                        .string => |s| s,
                        else => return,
                    } else return,
                    else => return,
                };
                try self.log.appendSlice(self.gpa, msg);
                try self.log.append(self.gpa, '\n');
            }
        },
    }
}

/// The first edits the server asked for and that are not yet taken; the
/// caller owns them, makes them and answers with `answerEdit`.
pub fn takeEdit(self: *Server) ?EditAsked {
    if (self.asked.items.len == 0) return null;
    return self.asked.orderedRemove(0);
}

/// Tells the server whether the edits it asked for by request `id` were
/// made, and if not, why.
pub fn answerEdit(self: *Server, id: jsonrpc.Id, applied: bool, reason: ?[]const u8) Allocator.Error!void {
    if (self.state == .ended) return;
    try self.send(try jsonrpc.response(self.gpa, id, .{ .applied = applied, .failureReason = if (applied) null else reason }));
}

/// Whether the server waits for the text of the file `path` at the
/// caller's version `seen`: it runs and has not had it.
pub fn wants(self: *const Server, path: []const u8, seen: u64) bool {
    if (self.state != .running) return false;
    for (self.docs.items) |d| if (std.mem.eql(u8, d.path, path)) return d.seen != seen;
    return true;
}

/// Gives the server the text of the file `path`, which is absolute, at the
/// caller's version `seen`: opens it, or sends its change since the last
/// time. Nothing is sent until the server has initialized.
pub fn update(self: *Server, path: []const u8, seen: u64, text: []const u8) Allocator.Error!void {
    if (self.state != .running) return;
    for (self.docs.items) |*d| if (std.mem.eql(u8, d.path, path)) {
        d.seen = seen;
        return self.change(d, text);
    };
    var d: Doc = .{ .path = try self.gpa.dupe(u8, path), .uri = &.{}, .text = &.{}, .seen = seen };
    errdefer freeDoc(self.gpa, &d);
    d.uri = try types.fileUri(self.gpa, path);
    d.text = try self.gpa.dupe(u8, text);
    try self.docs.append(self.gpa, d);
    try self.send(try jsonrpc.notification(self.gpa, "textDocument/didOpen", .{ .textDocument = .{ .uri = d.uri, .languageId = self.language_id, .version = d.version, .text = text } }));
}

fn change(self: *Server, d: *Doc, text: []const u8) Allocator.Error!void {
    const c = sync.change(d.text, text) orelse return;
    const whole: types.ContentChange = .{ .text = text };
    const sent = if (self.sync_kind == .full) whole else c;
    if (self.sync_kind != .none) {
        d.version += 1;
        try self.send(try jsonrpc.notification(self.gpa, "textDocument/didChange", .{
            .textDocument = .{ .uri = d.uri, .version = d.version },
            .contentChanges = &[_]types.ContentChange{sent},
        }));
    }
    if (Move.of(c)) |m| {
        try d.since_save.append(self.gpa, m);
        try diagnostics_mod.follow(self, d.path, m);
    }
    const copy = try self.gpa.dupe(u8, text);
    self.gpa.free(d.text);
    d.text = copy;
}

/// Tells the server that the file `path`, which it has open, was saved,
/// where `saves`, the caller's count of its saves, is not the one given
/// last; whether it was told.
pub fn saved(self: *Server, path: []const u8, saves: u64) Allocator.Error!bool {
    for (self.docs.items) |*d| if (std.mem.eql(u8, d.path, path)) {
        defer d.saves = saves;
        if (d.saves == null or d.saves == saves) return false;
        d.since_save.clearRetainingCapacity();
        return self.sendSave(d);
    };
    return false;
}

/// Tells the server of a save though no file it has open was: clangd reads
/// the open files again whose headers or commands changed.
pub fn lookAgain(self: *Server) Allocator.Error!void {
    if (self.docs.items.len != 0) _ = try self.sendSave(&self.docs.items[0]);
}

fn sendSave(self: *Server, d: *const Doc) Allocator.Error!bool {
    if (self.state != .running or self.save_kind == .none) return false;
    try self.send(try jsonrpc.notification(self.gpa, "textDocument/didSave", .{
        .textDocument = .{ .uri = d.uri },
        .text = @as(?[]const u8, if (self.save_kind == .with_text) d.text else null),
    }));
    return true;
}

/// Closes the file `path` on the server, and forgets its diagnostics.
pub fn close(self: *Server, path: []const u8) Allocator.Error!void {
    for (self.docs.items, 0..) |*d, i| if (std.mem.eql(u8, d.path, path)) {
        if (self.state == .running) try self.send(try jsonrpc.notification(self.gpa, "textDocument/didClose", .{ .textDocument = .{ .uri = d.uri } }));
        var gone = self.docs.swapRemove(i);
        freeDoc(self.gpa, &gone);
        break;
    };
    for (self.diagnostics.items, 0..) |*f, i| if (std.mem.eql(u8, f.path, path)) {
        f.arena.deinit();
        _ = self.diagnostics.swapRemove(i);
        self.diagnostics_version += 1;
        break;
    };
}

/// The files the server has open.
pub fn opened(self: *const Server) []const Doc {
    return self.docs.items;
}

pub const appendProblems = diagnostics_mod.appendProblems;

test {
    _ = @import("_test/server.zig");
}
