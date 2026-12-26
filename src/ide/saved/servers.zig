//! The language servers as data (#787): their processes go over as they are
//! (`running.zig`), with what of the protocol was agreed and the texts they
//! have, so that they are told of the next change as of any other. What was
//! asked and not answered is asked again by who wants it.

const std = @import("std");
const rstd = @import("rstd");
const language_servers = @import("../language_servers.zig");
const lsp = @import("../../lsp/__root__.zig");
const own = @import("own.zig").own;
const running = @import("running.zig");
const text = rstd.text;
const Move = @import("../../lsp/Move.zig");
const Process = @import("../../project/Process.zig");

const Allocator = std.mem.Allocator;
const Language = @import("../../project/__root__.zig").Settings.Language;
const Server = lsp.Server;
const types = rstd.lsp.types;

pub const Doc = struct { path: []const u8 = "", uri: []const u8 = "", version: i64 = 1, seen: u64 = 0, text: []const u8 = "", saves: ?u64 = null, since_save: []const Move = &.{} };
pub const File = struct { path: []const u8 = "", list: []const types.Diagnostic = &.{}, given: []const Server.FileDiagnostics.Given = &.{} };

/// `language_servers.Running` and its `Server`.
pub const One = struct {
    language: Language = .zig,
    command: []const u8 = "",
    root: []const u8 = "",
    setup: []const u8 = "",
    start: u64 = 0,
    counted: u64 = 0,
    written: u64 = 0,
    told: bool = false,
    process: usize = 0,
    /// What came of a message whose rest is still to come.
    unread: []const u8 = "",
    state: Server.State = .initializing,
    next_id: i64 = 1,
    initialize_id: i64 = 0,
    shutdown_id: ?i64 = null,
    sync_kind: types.SyncKind = .incremental,
    save_kind: types.SaveKind = .none,
    docs: []const Doc = &.{},
    diagnostics: []const File = &.{},
    diagnostics_version: u64 = 0,
    moves: u64 = 0,
    log: []const u8 = "",
    log_dropped: u64 = 0,
    end: ?Process.End = null,
    broken: ?[]const u8 = null,
    /// As JSON; empty for none.
    capabilities: []const u8 = "",
};

/// `server_log.Log`.
pub const Log = struct { language: Language = .zig, buf: ?text.Saved = null, of: u64 = 0, shown: u64 = 0 };

pub const Saved = struct {
    list: []const One = &.{},
    logs: []const Log = &.{},
    version: u64 = 0,
    starts: u64 = 0,

    pub fn take(giver: *running.Giver, s: *const language_servers.Servers) Allocator.Error!Saved {
        const arena = giver.arena;
        var list: std.ArrayList(One) = .empty;
        var logs: std.ArrayList(Log) = .empty;
        for (std.enums.values(Language)) |lang| {
            const log = s.logs.getPtrConst(lang);
            try logs.append(arena, .{ .language = lang, .buf = if (log.buf) |*b| try .take(arena, b) else null, .of = log.of, .shown = log.shown });
            const r = s.running.get(lang) orelse continue;
            const x = r.server;
            const docs = try arena.alloc(Doc, x.docs.items.len);
            for (docs, x.docs.items) |*to, d| to.* = .{ .path = d.path, .uri = d.uri, .version = d.version, .seen = d.seen, .text = d.text, .saves = d.saves, .since_save = d.since_save.items };
            const files = try arena.alloc(File, x.diagnostics.items.len);
            for (files, x.diagnostics.items) |*to, f| to.* = .{ .path = f.path, .list = f.list, .given = f.given };
            try list.append(arena, .{
                .language = lang,
                .command = r.command,
                .root = r.root,
                .setup = r.setup,
                .start = r.start,
                .counted = r.counted,
                .written = r.written,
                .told = r.told,
                .process = try giver.process(x.process),
                .unread = x.reader.buf.items[x.reader.used..],
                .state = x.state,
                .next_id = x.next_id,
                .initialize_id = x.initialize_id,
                .shutdown_id = x.shutdown_id,
                .sync_kind = x.sync_kind,
                .save_kind = x.save_kind,
                .docs = docs,
                .diagnostics = files,
                .diagnostics_version = x.diagnostics_version,
                .moves = x.moves,
                .log = x.log.items,
                .log_dropped = x.log_dropped,
                .end = x.end,
                .broken = x.broken,
                .capabilities = if (x.capabilities == .null) "" else try std.json.Stringify.valueAlloc(arena, x.capabilities, .{}),
            });
        }
        return .{ .list = list.items, .logs = logs.items, .version = s.version, .starts = s.starts };
    }

    pub fn put(self: *const Saved, taker: *running.Taker, s: *language_servers.Servers) running.Error!void {
        const gpa = s.gpa;
        for (self.logs) |*l| {
            const log = s.logs.getPtr(l.language);
            log.deinit();
            log.* = .{ .buf = if (l.buf) |*b| try b.make(gpa) else null, .of = l.of, .shown = l.shown };
        }
        for (self.list) |*x| {
            if (s.running.get(x.language) != null) return error.BadSaved;
            const server: *Server = try .adopt(gpa, taker.io, try taker.process(x.process), @tagName(x.language));
            // the frame has it from here on, to let go of
            s.running.set(x.language, .{ .server = server, .command = &.{}, .root = &.{}, .setup = &.{}, .start = x.start, .counted = x.counted, .written = x.written, .told = x.told });
            const r = if (s.running.getPtr(x.language).*) |*r| r else return error.BadSaved;
            r.command = try gpa.dupe(u8, x.command);
            r.root = try gpa.dupe(u8, x.root);
            r.setup = try gpa.dupe(u8, x.setup);
            try putServer(x, server);
        }
        s.version = self.version;
        s.starts = self.starts;
    }

    fn putServer(x: *const One, s: *Server) running.Error!void {
        const gpa = s.gpa;
        try s.reader.feed(gpa, x.unread);
        s.state = x.state;
        s.next_id = x.next_id;
        s.initialize_id = x.initialize_id;
        s.shutdown_id = x.shutdown_id;
        s.sync_kind = x.sync_kind;
        s.save_kind = x.save_kind;
        for (x.docs) |d| {
            const path = try gpa.dupe(u8, d.path);
            errdefer gpa.free(path);
            const uri = try gpa.dupe(u8, d.uri);
            errdefer gpa.free(uri);
            const body = try gpa.dupe(u8, d.text);
            errdefer gpa.free(body);
            var moves: std.ArrayList(Move) = .empty;
            errdefer moves.deinit(gpa);
            try moves.appendSlice(gpa, d.since_save);
            try s.docs.append(gpa, .{ .path = path, .uri = uri, .version = d.version, .seen = d.seen, .text = body, .saves = d.saves, .since_save = moves });
        }
        for (x.diagnostics) |f| {
            if (f.list.len != f.given.len) return error.BadSaved;
            var arena: std.heap.ArenaAllocator = .init(gpa);
            errdefer arena.deinit();
            const a = arena.allocator();
            const path = try a.dupe(u8, f.path);
            const list = try a.alloc(types.Diagnostic, f.list.len);
            for (list, f.list) |*to, d| to.* = try own(a, d);
            const given = try a.dupe(Server.FileDiagnostics.Given, f.given);
            try s.diagnostics.append(gpa, .{ .arena = arena, .path = path, .list = list, .given = given });
        }
        s.diagnostics_version = x.diagnostics_version;
        s.moves = x.moves;
        try s.log.appendSlice(gpa, x.log);
        s.log_dropped = x.log_dropped;
        if (x.broken) |b| s.broken = if (b.len == 0) "" else try s.lasting().dupe(u8, b);
        if (x.end) |e| s.end = switch (e) {
            .failed => |why| .{ .failed = try s.lasting().dupe(u8, why) },
            else => e,
        };
        if (x.capabilities.len != 0) {
            const a = s.lasting();
            s.capabilities = std.json.parseFromSliceLeaky(std.json.Value, a, try a.dupe(u8, x.capabilities), .{}) catch |err| return switch (err) {
                error.OutOfMemory => error.OutOfMemory,
                else => error.BadSaved,
            };
        }
    }
};
