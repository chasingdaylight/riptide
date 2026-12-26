//! The text of a session's file (#772; `docs/design.md`, "Reopening as it
//! was left"): a line with the format's number, one with the project's
//! folder, the parts, each after a head with its kind, length and hashes, and
//! a last line with how many there are. A part that is damaged or cut off
//! leaves the others readable, and one of a kind this build does not know
//! is named like it.

const std = @import("std");
const text = @import("rstd").text;

const Allocator = std.mem.Allocator;
const Format = @FieldType(text.Buffer, "format");

/// The format written. A part or a field that is new does not change it.
pub const version = 1;
const magic = "riptide session ";

pub const Kind = enum {
    /// A text not saved, as its bytes, named by its path.
    text,
    /// ZON of a plain struct (`saved/written.zig`).
    part,
};

pub const Part = struct {
    kind: Kind = .part,
    name: []const u8 = "",
    bytes: []const u8 = "",
    /// A text's, as its file is to be written.
    format: Format = .{},
};

pub fn write(w: *std.Io.Writer, root: []const u8, parts: []const Part) std.Io.Writer.Error!void {
    try w.print("{s}{d}\nproject {s}\n", .{ magic, version, root });
    for (parts) |*p| try writePart(w, @tagName(p.kind), p);
    try w.print("end {d}\n", .{parts.len});
}

pub fn writePart(w: *std.Io.Writer, kind: []const u8, p: *const Part) std.Io.Writer.Error!void {
    var buf: [40]u8 = undefined;
    const format = formatText(p, &buf);
    const h: Head = .{ .kind = kind, .len = p.bytes.len, .hash = std.hash.Wyhash.hash(0, p.bytes), .format = format, .rest = p.name };
    try w.print("{s} {d} {x:0>16} {x:0>16} {s}{s}\n", .{ h.kind, h.len, h.hash, h.check(), h.format, h.rest });
    try w.writeAll(p.bytes);
    try w.writeByte('\n');
}

fn formatText(p: *const Part, buf: []u8) []const u8 {
    if (p.kind != .text) return "";
    return std.mem.print(buf, "{t} {t} ", .{ p.format.encoding, p.format.line_ending }) catch "";
}

pub const Read = struct {
    root: []const u8 = "",
    parts: []const Part = &.{},
    /// What could not be read, by name, for the status bar.
    bad: []const []const u8 = &.{},
};

/// The project's folder of the file that begins with `bytes`; null for one
/// that is no session's.
pub fn rootOf(bytes: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, bytes, magic)) return null;
    var lines = std.mem.splitScalar(u8, bytes, '\n');
    _ = lines.next();
    const line = lines.next() orelse return null;
    const key = "project ";
    // cut within the line
    if (lines.next() == null or !std.mem.startsWith(u8, line, key)) return null;
    return line[key.len..];
}

/// What can be read of `bytes`, in `arena`; the strings are `bytes`'.
pub fn read(arena: Allocator, bytes: []const u8) Allocator.Error!Read {
    var out: Read = .{ .root = rootOf(bytes) orelse "" };
    var parts: std.ArrayList(Part) = .empty;
    var bad: std.ArrayList([]const u8) = .empty;
    var at: usize = 0;
    if (rootOf(bytes) != null) {
        const first = lineAt(bytes, 0);
        const number = std.fmt.parseInt(u32, first[magic.len..], 10) catch 0;
        if (number != version) try bad.append(arena, "what a newer RIPTIDE wrote");
        at = first.len + 1;
        at += lineAt(bytes, at).len + 1;
    } else try bad.append(arena, "its first lines");

    var ended = false;
    var lost = false;
    while (at < bytes.len) {
        const line = lineAt(bytes, at);
        const start = @min(at + line.len + 1, bytes.len);
        if (endOf(line)) |n| if (start == bytes.len) {
            ended = n == parts.items.len + bad.items.len or bad.items.len != 0;
            break;
        };
        const h = headOf(line) orelse {
            // nothing here says how long it is: the next head is looked for
            lost = true;
            at = start;
            continue;
        };
        if (h.len > bytes.len - start) {
            try bad.append(arena, nameOf(&h));
            at = start;
            continue;
        }
        const body = bytes[start..][0..h.len];
        at = start + h.len + 1;
        const p = partOf(&h, body) orelse {
            try bad.append(arena, nameOf(&h));
            continue;
        };
        try parts.append(arena, p);
    }
    if (bad.items.len == 0 and (lost or !ended)) try bad.append(arena, "a part that is damaged or cut off");
    out.parts = parts.items;
    out.bad = bad.items;
    return out;
}

/// What says how long a part is, with a hash of its own, so that one that is
/// damaged is not followed.
const Head = struct {
    kind: []const u8,
    len: usize,
    /// The bytes'.
    hash: u64,
    /// Before `rest` where it is written.
    format: []const u8 = "",
    rest: []const u8,

    fn check(self: *const Head) u64 {
        var h: std.hash.Wyhash = .init(self.hash);
        h.update(std.mem.asBytes(&@as(u64, self.len)));
        for ([_][]const u8{ self.kind, " ", self.format, self.rest }) |s| h.update(s);
        return h.final();
    }
};

/// What to call the part of `h`: a text by its path.
fn nameOf(h: *const Head) []const u8 {
    if (h.rest.len == 0) return h.kind;
    if (!std.mem.eql(u8, h.kind, @tagName(Kind.text))) return h.rest;
    var words = std.mem.splitScalar(u8, h.rest, ' ');
    for (0..2) |_| _ = words.next();
    return if (words.rest().len != 0) words.rest() else h.rest;
}

/// The part of `h`; null where its bytes are not those written, or its kind
/// is not known.
fn partOf(h: *const Head, body: []const u8) ?Part {
    var p: Part = .{ .kind = std.meta.stringToEnum(Kind, h.kind) orelse return null, .name = h.rest, .bytes = body };
    if (std.hash.Wyhash.hash(0, body) != h.hash) return null;
    if (p.kind == .text) {
        var words = std.mem.splitScalar(u8, h.rest, ' ');
        p.format.encoding = std.meta.stringToEnum(@TypeOf(p.format.encoding), words.next() orelse "") orelse return null;
        p.format.line_ending = std.meta.stringToEnum(@TypeOf(p.format.line_ending), words.next() orelse "") orelse return null;
        p.name = words.rest();
    }
    return p;
}

fn headOf(line: []const u8) ?Head {
    var words = std.mem.splitScalar(u8, line, ' ');
    const kind = words.next() orelse return null;
    const len = std.fmt.parseInt(usize, words.next() orelse return null, 10) catch return null;
    const hash = std.fmt.parseInt(u64, words.next() orelse return null, 16) catch return null;
    const check = std.fmt.parseInt(u64, words.next() orelse return null, 16) catch return null;
    const h: Head = .{ .kind = kind, .len = len, .hash = hash, .rest = words.rest() };
    return if (h.check() == check) h else null;
}

/// The number of the last line, if `line` is one.
fn endOf(line: []const u8) ?usize {
    if (!std.mem.startsWith(u8, line, "end ")) return null;
    return std.fmt.parseInt(usize, line["end ".len..], 10) catch null;
}

fn lineAt(bytes: []const u8, at: usize) []const u8 {
    const rest = bytes[@min(at, bytes.len)..];
    return rest[0 .. std.mem.findScalar(u8, rest, '\n') orelse rest.len];
}
