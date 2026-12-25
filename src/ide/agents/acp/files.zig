//! The files an ACP agent reads and writes through RIPTIDE (#467), as the
//! design has them: inside the project's folder, a read answered from the
//! file's buffer where it is open (its changes not saved with it), else
//! from the disk, and a write made through the buffer and saved, or on
//! the disk (`file_writes.zig`). RIPTIDE asks in its popup before a write
//! over changes not saved (#455), and before a read or a write outside the
//! folder or a write of a file that runs code or grants permissions, as
//! the protocol's "File System" asks.

const std = @import("std");
const rstd = @import("rstd");
const Frame = @import("../../Frame.zig");
const Agents = @import("Agents.zig");
const Connection = @import("Connection.zig");
const file_writes = @import("../file_writes.zig");
const ide_files = @import("../ide_files.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Client = rstd.acp.Client;
const path = Io.Dir.path;

/// The most of a file read for an agent.
pub const max_read = 64 << 20;

/// JSON-RPC's code for a request that failed, for the user's No.
pub const refused = -32603;

/// The folders and files whose writes RIPTIDE asks about: they run code
/// or grant permissions.
const guarded_folders = [_][]const u8{ ".git", ".riptide", ".vscode", ".claude", ".opencode" };
const guarded_files = [_][]const u8{ "opencode.json", "opencode.jsonc", ".mcp.json" };

/// Answers the requests of `c` that can be answered now, in order; the
/// first that waits for the user's answer holds up those after it.
/// Whether any was answered.
pub fn answer(fr: *Frame, agents: *Agents, c: *Connection, arena: Allocator) Allocator.Error!bool {
    var any = false;
    while (c.files.items.len != 0) {
        const body = try reply(fr, agents, c.files.items[0], arena) orelse break;
        try c.answerFile(0, body);
        any = true;
    }
    return any;
}

/// The answer to `f`, in `gpa`; null while the user is asked.
fn reply(fr: *Frame, agents: *Agents, f: Connection.FileAsk, arena: Allocator) Allocator.Error!?[]u8 {
    const gpa = agents.gpa;
    if (!path.isAbsolute(f.path)) return try Client.answerError(gpa, f.id, Client.invalid_params, "The path is not absolute.");
    const root = if (fr.projects.current) |*pr| pr.root else "";
    const inside = within(root, f.path);
    const name = path.basename(f.path);
    if (!f.write) {
        if (!inside) {
            const yes = try agents.question.confirm(gpa, f.serial, try arena.print("Let the agent read {s}?", .{name}), try arena.print("It is outside the project's folder: {s}", .{f.path})) orelse return null;
            if (!yes) return try Client.answerError(gpa, f.id, refused, "The user said No in RIPTIDE.");
        }
        const text = try read(fr, arena, f.path) orelse return try Client.answerError(gpa, f.id, Client.resource_not_found, "The file is not there or cannot be read.");
        return try Client.answerRead(gpa, f.id, lines(text, f.line, f.limit));
    }
    const d = ide_files.find(fr, f.path);
    const why: ?[]const u8 = if (!inside)
        try arena.print("It is outside the project's folder: {s}", .{f.path})
    else if (guarded(root, f.path))
        "It is a file that runs code or grants permissions."
    else if (if (d) |doc| doc.buf.isModified() else false)
        "Its changes not saved are replaced; Undo brings them back."
    else
        null;
    if (why) |w| {
        const yes = try agents.question.confirm(gpa, f.serial, try arena.print("Let the agent write {s}?", .{name}), w) orelse return null;
        if (!yes) return try Client.answerError(gpa, f.id, refused, "The user said No in RIPTIDE.");
    }
    if (try file_writes.save(fr, arena, f.path, f.content)) |failure| return try Client.answerError(gpa, f.id, refused, failure);
    fr.setStatus(try arena.print("Saved {s} for the agent", .{name}));
    return try Client.answerWrite(gpa, f.id);
}

/// The file's text: its buffer's where it is open, else the disk's; null
/// where it cannot be read.
pub fn read(fr: *Frame, arena: Allocator, p: []const u8) Allocator.Error!?[]const u8 {
    if (ide_files.find(fr, p)) |d| return try d.buf.slice(arena, .{ .min = 0, .max = d.buf.len() });
    const io = fr.io orelse return null;
    return Io.Dir.cwd().readFileAlloc(io, p, arena, .limited(max_read)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => null,
    };
}

/// The lines of `text` from `line` (1-based; the first for null), `limit`
/// of them (all for null), with their line ends.
pub fn lines(text: []const u8, line: ?u32, limit: ?u32) []const u8 {
    var start: usize = 0;
    var n: u32 = 1;
    while (n < (line orelse 1)) : (n += 1) {
        const e = std.mem.findScalarPos(u8, text, start, '\n') orelse return "";
        start = e + 1;
    }
    const count = limit orelse return text[start..];
    var end = start;
    for (0..count) |_| {
        const e = std.mem.findScalarPos(u8, text, end, '\n') orelse return text[start..];
        end = e + 1;
    }
    return text[start..end];
}

/// Whether `p` is in the folder `root`, by Windows' rules for names, with
/// no `..` in it.
pub fn within(root: []const u8, p: []const u8) bool {
    if (root.len == 0 or p.len <= root.len) return false;
    if (!samePath(normal(root), p[0..normal(root).len])) return false;
    const rest = p[normal(root).len..];
    if (rest.len == 0 or !path.isSep(rest[0])) return false;
    var it = std.mem.tokenizeAny(u8, rest, "\\/");
    while (it.next()) |part| if (std.mem.eql(u8, part, "..")) return false;
    return true;
}

/// Whether `a` and `b` name the same folder.
pub fn sameFolder(a: []const u8, b: []const u8) bool {
    return normal(a).len == normal(b).len and samePath(normal(a), normal(b));
}

/// Whether `a` and `b` name the same path, case and separators aside.
fn samePath(a: []const u8, b: []const u8) bool {
    for (a, b) |x, y| {
        if (path.isSep(x) and path.isSep(y)) continue;
        if (std.ascii.toLower(x) != std.ascii.toLower(y)) return false;
    }
    return true;
}

/// `root` without a separator at its end.
fn normal(root: []const u8) []const u8 {
    return std.mem.trimEnd(u8, root, "\\/");
}

/// Whether a write of `p`, in `root`, is asked about: under a folder of
/// `guarded_folders`, or a file of `guarded_files`.
pub fn guarded(root: []const u8, p: []const u8) bool {
    const rest = p[normal(root).len..];
    var it = std.mem.tokenizeAny(u8, rest, "\\/");
    var last: []const u8 = "";
    while (it.next()) |part| {
        if (it.peek() != null) {
            for (guarded_folders) |g| if (std.ascii.eqlIgnoreCase(part, g)) return true;
        }
        last = part;
    }
    for (guarded_files) |g| if (std.ascii.eqlIgnoreCase(last, g)) return true;
    return false;
}

test {
    _ = @import("_test/files.zig");
}
