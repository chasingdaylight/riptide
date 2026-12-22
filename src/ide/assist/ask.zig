//! Asking a document's language server about a place in it: the server of
//! its language, given the text as it is now, and the request sent with
//! the document's URI and the place's position.

const std = @import("std");
const language_servers = @import("../language_servers.zig");
const lsp = @import("../../lsp/__root__.zig");
const project_mod = @import("../../project/__root__.zig");
const Document = @import("../documents.zig").Document;
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Language = project_mod.Settings.Language;
const features = @import("rstd").lsp.features;
const Position = @import("rstd").lsp.types.Position;
const Server = lsp.Server;

/// A request sent: whose server, and its ID.
pub const Pending = struct { lang: Language, id: i64 };

/// The server of `doc`'s language, while one runs and has initialized.
pub fn serverOf(fr: *Frame, doc: *const Document) ?struct { server: *Server, lang: Language } {
    const lang = language_servers.languageOf(doc.path) orelse return null;
    const server = fr.servers.get(lang) orelse return null;
    if (server.state != .running) return null;
    return .{ .server = server, .lang = lang };
}

/// The server of `doc` with its text as it is now, and the document's URI
/// there; `arena` holds the path.
pub fn current(fr: *Frame, arena: Allocator, doc: *Document) Allocator.Error!?struct { server: *Server, lang: Language, uri: []const u8 } {
    const s = serverOf(fr, doc) orelse return null;
    const io = fr.io orelse return null;
    if (doc.buf.len() > language_servers.max_bytes) return null;
    const path = try fr.projects.absolute(arena, io, doc.path);
    if (s.server.wants(path, doc.buf.version)) {
        try s.server.update(path, doc.buf.version, try doc.buf.slice(arena, .{ .min = 0, .max = doc.buf.len() }));
    }
    for (s.server.opened()) |d| if (std.mem.eql(u8, d.path, path)) return .{ .server = s.server, .lang = s.lang, .uri = d.uri };
    return null;
}

/// Sends `method` about byte `off` of `doc` to its server, with the
/// document and the position as its parameters; null where no server runs
/// for it.
pub fn at(fr: *Frame, arena: Allocator, doc: *Document, off: u64, method: []const u8) Allocator.Error!?Pending {
    const w = (try where(fr, arena, doc, off)) orelse return null;
    const id = (try w.server.request(method, .{ .textDocument = .{ .uri = w.uri }, .position = w.position })) orelse return null;
    return .{ .lang = w.lang, .id = id };
}

/// Byte `off` of `doc` as its server has it: the server, with the text as
/// it is now, the document's URI there and the position.
pub fn where(fr: *Frame, arena: Allocator, doc: *Document, off: u64) Allocator.Error!?struct { server: *Server, lang: Language, uri: []const u8, position: Position } {
    const c = (try current(fr, arena, doc)) orelse return null;
    return .{ .server = c.server, .lang = c.lang, .uri = c.uri, .position = try lsp.positions.positionAt(arena, &doc.buf, off) };
}

/// The answer to `p`, once it came; the caller owns it. Null meanwhile,
/// and for a server that ended, whose answers will not come.
pub fn take(fr: *Frame, p: Pending) ?Server.Answer {
    const server = fr.servers.get(p.lang) orelse return null;
    return server.take(p.id);
}

/// Whether the answer to `p` can still come.
pub fn waiting(fr: *Frame, p: Pending) bool {
    const server = fr.servers.get(p.lang) orelse return false;
    return server.state == .running and server.requests.has(p.id);
}

/// Forgets `p`, telling its server.
pub fn cancel(fr: *Frame, p: Pending) Allocator.Error!void {
    const server = fr.servers.get(p.lang) orelse return;
    try server.cancel(p.id);
}

/// The characters of `provider`'s option `field` that `doc`'s server
/// gives (`completionProvider`'s `triggerCharacters`), in `arena`.
pub fn characters(fr: *Frame, arena: Allocator, doc: *const Document, provider: []const u8, field: []const u8) Allocator.Error![]const []const u8 {
    const s = serverOf(fr, doc) orelse return &.{};
    return features.characters(arena, s.server.capabilities, provider, field);
}
