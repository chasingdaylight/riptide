//! The language servers of the project open: one for each language whose
//! server the project's settings name (`zig_server`, `c_server`) or, where
//! they name none, an installed package gives (`packages.zig`), started
//! in the project's folder when a file of that language is open, given the
//! open files of its language as they change, and shut down when the
//! project or the setting changes. A server that ends is not started again
//! until then, or until Restart Language Servers. Their diagnostics join
//! the build's problems (`problems.zig`), and their logs are kept for
//! their views (`server_log.zig`). Each is told of the project as its
//! build reads it (`server_setup.zig`).

const std = @import("std");
const lsp = @import("../lsp/__root__.zig");
const project_mod = @import("../project/__root__.zig");
const clangd_database = @import("clangd_database.zig");
const server_log = @import("server_log.zig");
const server_setup = @import("server_setup.zig");
const syntax = @import("../syntax/__root__.zig");
const Frame = @import("Frame.zig");
const Launch = @import("packages.zig").Packages.Launch;

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Language = project_mod.Settings.Language;
const Problem = project_mod.problems.Problem;
const Server = lsp.Server;

/// Files larger than this are not given to a server.
pub const max_bytes = 16 << 20;

/// A server, and what it was started with.
const Running = struct {
    server: *Server,
    /// The setting, the project's folder and what of its settings the
    /// server was told (`server_setup.key`).
    command: []u8,
    root: []u8,
    setup: []u8,
    /// Which start it was, counting from 1 (`Servers.starts`).
    start: u64,
    /// The server's diagnostics version last counted.
    counted: u64 = 0,
    /// The project's changes and its database's, when clangd was last told
    /// of a save.
    written: u64 = 0,
    /// Whether its end was told in the status bar.
    told: bool = false,
};

pub const Servers = struct {
    gpa: Allocator,
    running: std.EnumArray(Language, ?Running) = .initFill(null),
    /// Counts the changes of the servers' diagnostics, a server's end
    /// included, for the problems list.
    version: u64 = 0,
    /// Counts the servers started, for what was asked of those before.
    starts: u64 = 0,
    /// Each language's logs as their views show them.
    logs: std.EnumArray(Language, server_log.Log) = .initFill(.{}),
    /// What clangd is given for a project of `zig cc`'s commands.
    database: clangd_database.Database,

    pub fn init(gpa: Allocator) Servers {
        return .{ .gpa = gpa, .database = .init(gpa) };
    }

    /// Shuts every server down, waiting for each a little.
    pub fn deinit(self: *Servers) void {
        for (std.enums.values(Language)) |lang| self.stop(lang);
        for (&self.logs.values) |*l| l.deinit();
        self.database.deinit();
    }

    fn stop(self: *Servers, lang: Language) void {
        const slot = self.running.getPtr(lang);
        const r = slot.* orelse return;
        r.server.finish();
        self.free(r);
        slot.* = null;
        self.version += 1;
    }

    fn free(self: *Servers, r: Running) void {
        self.gpa.free(r.command);
        self.gpa.free(r.root);
        self.gpa.free(r.setup);
    }

    /// Forgets the servers, whose processes another interface has now (#787).
    pub fn letGo(self: *Servers) void {
        for (&self.running.values) |*slot| {
            const r = slot.* orelse continue;
            r.server.letGo();
            self.free(r);
            slot.* = null;
        }
    }

    /// Starts `exe` with `arguments` for `lang`, as the setting `command`
    /// names it, told the project's settings `setup`.
    fn start(self: *Servers, io: Io, lang: Language, command: []const u8, exe: []const u8, arguments: []const []const u8, setup: server_setup.Setup, key: []const u8, root: []const u8, options: project_mod.Process.Options) (Allocator.Error || std.Thread.SpawnError)!void {
        const own_command = try self.gpa.dupe(u8, command);
        errdefer self.gpa.free(own_command);
        const own_root = try self.gpa.dupe(u8, root);
        errdefer self.gpa.free(own_root);
        const own_key = try self.gpa.dupe(u8, key);
        errdefer self.gpa.free(own_key);
        const argv = try std.mem.concat(self.gpa, []const u8, &.{ &.{exe}, arguments, setup.arguments });
        defer self.gpa.free(argv);
        const server = try Server.start(self.gpa, io, argv, root, @tagName(lang), setup.options, options);
        self.starts += 1;
        self.running.set(lang, .{ .server = server, .command = own_command, .root = own_root, .setup = own_key, .start = self.starts });
    }

    /// The servers' diagnostics as problems, appended to `out` in `arena`.
    pub fn appendProblems(self: *const Servers, arena: Allocator, out: *std.ArrayList(Problem)) Allocator.Error!void {
        for (std.enums.values(Language)) |lang| {
            const r = self.running.get(lang) orelse continue;
            if (r.server.end != null) continue;
            try r.server.appendProblems(arena, out);
        }
    }

    /// Counts the changes of the texts the servers have, which move their
    /// diagnostics.
    pub fn moves(self: *const Servers) u64 {
        var n: u64 = 0;
        for (self.running.values) |r| n +%= if (r) |x| x.server.moves else 0;
        return n;
    }

    /// The server of `lang`, while one runs.
    pub fn get(self: *const Servers, lang: Language) ?*Server {
        const r = self.running.get(lang) orelse return null;
        return r.server;
    }

    /// Whether a server of `lang` was started and has not ended.
    pub fn runs(self: *const Servers, lang: Language) bool {
        const s = self.get(lang) orelse return false;
        return s.end == null;
    }

    /// Which start the server of `lang` was, while one runs; 0 for none.
    pub fn startOf(self: *const Servers, lang: Language) u64 {
        const r = self.running.get(lang) orelse return 0;
        return r.start;
    }

    /// Stops every server, its log kept, for each to start again as a
    /// file of its language is open.
    pub fn restart(self: *Servers) Allocator.Error!void {
        for (std.enums.values(Language)) |lang| {
            const r = self.running.get(lang) orelse continue;
            _ = try server_log.sync(self.gpa, self.logs.getPtr(lang), r.server, r.start);
            self.stop(lang);
        }
        // Zig is asked again too
        self.database.reset();
    }
};

/// The language server language of the file `path`, if any.
pub fn languageOf(path: []const u8) ?Language {
    return switch (syntax.Language.fromPath(path) orelse return null) {
        .c => .c,
        .zig => .zig,
        .markdown, .markdown_inline => null,
    };
}

/// Starts and stops the servers as the project, its settings and the open
/// files ask, takes what they sent, and gives them the files' changes;
/// `arena` holds the frame's scratch.
pub fn poll(fr: *Frame, arena: Allocator) Allocator.Error!void {
    const s = &fr.servers;
    const io = fr.io orelse return;
    const p = if (fr.projects.current) |*p| p else {
        for (std.enums.values(Language)) |lang| s.stop(lang);
        return;
    };
    const root = try fr.projects.absolute(arena, io, p.root);
    for (std.enums.values(Language)) |lang| {
        // the project's, else the installed package's
        const setting = p.settings.server(lang);
        const launch: ?Launch = if (setting.len != 0) .{ .program = setting } else try fr.packages.serverFor(arena, lang);
        const command = if (launch) |l| l.program else "";
        const wanted = command.len != 0 and (s.running.get(lang) != null or anyOpen(fr, lang));
        // clangd starts once Zig has said where its headers are
        const database = if (lang == .c and wanted and p.compile_commands != null) try clangd_database.poll(fr, arena, io, p, root) orelse continue else "";
        const key = try server_setup.key(arena, lang, p, database);
        if (s.running.get(lang)) |r| {
            if (!std.mem.eql(u8, r.command, command) or !std.mem.eql(u8, r.root, root) or !std.mem.eql(u8, r.setup, key)) s.stop(lang);
        }
        if (command.len == 0) {
            if (anyOpen(fr, lang)) offer(fr, lang);
            continue;
        }
        if (s.running.get(lang) == null) {
            if (!anyOpen(fr, lang)) continue;
            const arguments = if (launch) |l| l.arguments else &.{};
            const setup = try server_setup.of(arena, lang, p, root, database);
            s.start(io, lang, command, try server_setup.programPath(arena, command, root), arguments, setup, key, root, fr.projects.process_options) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {
                    fr.setStatus("Language server not started: no thread could be started for it");
                    continue;
                },
            };
        }
        const r = if (s.running.getPtr(lang).*) |*r| r else continue;
        _ = try r.server.poll();
        _ = try server_log.sync(s.gpa, s.logs.getPtr(lang), r.server, r.start);
        if (r.server.diagnostics_version != r.counted) {
            r.counted = r.server.diagnostics_version;
            s.version += 1;
        }
        if (r.server.end) |e| {
            if (!r.told) {
                // its diagnostics go with it
                tellEnd(fr, r, e);
                s.version += 1;
            }
            r.told = true;
            continue;
        }
        const told = try give(fr, arena, io, r.server, lang);
        if (lang == .c) {
            const written = fr.projects.stales() + s.database.writes;
            if (r.written != written and !told) try r.server.lookAgain();
            r.written = written;
        }
    }
}

/// Says once in the status bar that the index has a server for `lang`,
/// which has none.
fn offer(fr: *Frame, lang: Language) void {
    const pk = &fr.packages;
    if (pk.offered.contains(lang)) return;
    const m = pk.offerFor(lang) orelse return;
    pk.offered.insert(lang);
    pk.suggested = lang;
    var buf: [256]u8 = undefined;
    fr.setStatus(std.fmt.bufPrint(&buf, "No {s} language server: the package {s} has one; install it from the Packages view", .{ @tagName(lang), m.title }) catch "A language server is in the Packages view");
}

/// Whether a file of `lang` is open.
fn anyOpen(fr: *const Frame, lang: Language) bool {
    for (fr.documents.list.items) |d| if (languageOf(d.path) == lang) return true;
    return false;
}

/// Gives `server` the open files of `lang` that changed or were saved, and
/// closes on it those no longer open; whether it was told of a save.
fn give(fr: *Frame, arena: Allocator, io: Io, server: *Server, lang: Language) Allocator.Error!bool {
    var told = false;
    var open: std.ArrayList([]const u8) = .empty;
    for (fr.documents.list.items) |d| {
        if (languageOf(d.path) != lang or d.buf.len() > max_bytes) continue;
        const path = try fr.projects.absolute(arena, io, d.path);
        try open.append(arena, path);
        if (server.wants(path, d.buf.version)) {
            const text = try d.buf.slice(arena, .{ .min = 0, .max = d.buf.len() });
            try server.update(path, d.buf.version, text);
        }
        if (try server.saved(path, d.saves)) told = true;
    }
    var i = server.opened().len;
    while (i > 0) {
        i -= 1;
        const path = server.opened()[i].path;
        const still = for (open.items) |o| {
            if (std.mem.eql(u8, o, path)) break true;
        } else false;
        if (!still) try server.close(path);
    }
    return told;
}

/// Says in the status bar that the server of `r` ended, and how.
fn tellEnd(fr: *Frame, r: *const Running, e: Server.End) void {
    var buf: [512]u8 = undefined;
    const name = std.Io.Dir.path.basename(r.command);
    const text = switch (e) {
        .exited => |code| std.fmt.bufPrint(&buf, "Language server {s} ended with exit code {d}", .{ name, code }),
        .killed, .stopped => std.fmt.bufPrint(&buf, "Language server {s} ended", .{name}),
        .failed => std.fmt.bufPrint(&buf, "Language server {s} could not be started", .{name}),
    } catch "Language server ended";
    fr.setStatus(text);
}
