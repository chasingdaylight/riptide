//! What an Agent tab's prompt carries besides its text (#539, #535),
//! listed above it until it is sent: files of the project and their lines,
//! added by Send Reference to Agent and Attach File to Agent, and images
//! from the clipboard; and what the agent is to be told of an edit's hunks
//! kept (#525), which goes first. How each goes is what the agent takes ("Content" of
//! the Agent Client Protocol, schema 1.39.1): a file's text as an embedded
//! `resource` where it offers `embeddedContext`, which the specification
//! prefers; an image as `image` where it offers that; else a
//! `resource_link`, which every agent takes. A URI names the lines as
//! Zed's mentions do (`file:///C:/src/main.zig#L3:5`;
//! `crates/acp_thread/src/mention.rs`). The user's message shows each by
//! its name, `main.zig (3:5)`.

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const types = rstd.acp.types;
const path = std.Io.Dir.path;

/// The most of a file's text embedded, and of an image sent; a larger one
/// goes as a link.
pub const max_text = 256 << 10;
pub const max_image = 16 << 20;

/// A file of the project, by its absolute path, and its lines (1-based,
/// the last included) where a selection gave them; or an image of the
/// clipboard's, whose path is empty.
pub const Attachment = struct {
    path: []u8,
    lines: ?[2]u64 = null,
    /// The image, as a PNG file, and its number in the prompt.
    png: []u8 = "",
    number: usize = 0,
    /// Text for the agent about the edit of `path`, sent before the prompt's.
    note: []u8 = "",

    fn same(self: Attachment, p: []const u8, lines: ?[2]u64) bool {
        if (self.png.len != 0 or self.note.len != 0 or !std.ascii.eqlIgnoreCase(self.path, p)) return false;
        const a = self.lines orelse return lines == null;
        const b = lines orelse return false;
        return a[0] == b[0] and a[1] == b[1];
    }

    fn free(self: Attachment, gpa: Allocator) void {
        gpa.free(self.path);
        gpa.free(self.png);
        gpa.free(self.note);
    }
};

/// The attachments of one prompt, in `gpa`.
pub const List = struct {
    gpa: Allocator,
    items: std.ArrayList(Attachment) = .empty,

    pub fn init(gpa: Allocator) List {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *List) void {
        self.clear();
        self.items.deinit(self.gpa);
    }

    /// Adds the file `p` and its `lines`, unless the list has them.
    pub fn add(self: *List, p: []const u8, lines: ?[2]u64) Allocator.Error!void {
        for (self.items.items) |a| if (a.same(p, lines)) return;
        const copy = try self.gpa.dupe(u8, p);
        errdefer self.gpa.free(copy);
        try self.items.append(self.gpa, .{ .path = copy, .lines = lines });
    }

    /// Adds the image `png`, a PNG file, which it takes.
    pub fn addImage(self: *List, png: []u8) Allocator.Error!void {
        errdefer self.gpa.free(png);
        var n: usize = 1;
        for (self.items.items) |a| n = @max(n, a.number + 1);
        try self.items.append(self.gpa, .{ .path = "", .png = png, .number = n });
    }

    /// Adds `text` for the agent about the edit of `p`.
    pub fn addNote(self: *List, p: []const u8, text: []const u8) Allocator.Error!void {
        const copy = try self.gpa.dupe(u8, p);
        errdefer self.gpa.free(copy);
        const own = try self.gpa.dupe(u8, text);
        errdefer self.gpa.free(own);
        try self.items.append(self.gpa, .{ .path = copy, .note = own });
    }

    /// Drops the notes, which another session knows nothing of.
    pub fn dropNotes(self: *List) void {
        var i: usize = self.items.items.len;
        while (i > 0) {
            i -= 1;
            if (self.items.items[i].note.len != 0) self.remove(i);
        }
    }

    pub fn remove(self: *List, i: usize) void {
        if (i >= self.items.items.len) return;
        self.items.orderedRemove(i).free(self.gpa);
    }

    pub fn clear(self: *List) void {
        for (self.items.items) |a| a.free(self.gpa);
        self.items.clearRetainingCapacity();
    }

    pub fn hasImage(self: *const List) bool {
        for (self.items.items) |a| if (a.png.len != 0) return true;
        return false;
    }
};

/// The name shown for `a`: the file's name and its lines, or the image's
/// number.
pub fn name(arena: Allocator, a: Attachment) Allocator.Error![]const u8 {
    if (a.png.len != 0) return arena.print("image {d}", .{a.number});
    const base = path.basename(a.path);
    if (a.note.len != 0) return arena.print("the hunks kept of {s}", .{base});
    const l = a.lines orelse return base;
    if (l[0] == l[1]) return arena.print("{s} ({d})", .{ base, l[0] });
    return arena.print("{s} ({d}:{d})", .{ base, l[0], l[1] });
}

/// The `file:` URI of `a`, its lines as the fragment.
pub fn uri(arena: Allocator, a: Attachment) Allocator.Error![]const u8 {
    const base = try rstd.lsp.types.fileUri(arena, a.path);
    const l = a.lines orelse return base;
    return arena.print("{s}#L{d}:{d}", .{ base, l[0], l[1] });
}

/// Reads a file whole, as it stands in RIPTIDE; null where it cannot be.
pub const Reader = struct {
    ctx: *anyopaque,
    func: *const fn (ctx: *anyopaque, arena: Allocator, p: []const u8) Allocator.Error!?[]const u8,
};

/// What the agent takes in a prompt beside text and links.
pub const Takes = struct { image: bool = false, embedded: bool = false };

/// The prompt's blocks: the notes, its text, where there is some, then each
/// attachment. An image of the clipboard's is left out where the agent
/// takes none.
pub fn blocks(arena: Allocator, text: []const u8, list: []const Attachment, takes: Takes, reader: ?Reader) Allocator.Error![]const types.PromptBlock {
    var out: std.ArrayList(types.PromptBlock) = .empty;
    for (list) |a| if (a.note.len != 0) try out.append(arena, .{ .text = a.note });
    if (text.len != 0) try out.append(arena, .{ .text = text });
    for (list) |a| {
        if (a.note.len != 0) continue;
        if (a.png.len != 0) {
            if (takes.image) try out.append(arena, .{ .image = .{ .data = a.png, .mime = "image/png" } });
        } else try out.append(arena, try embedded(arena, a, takes, reader) orelse .{ .resource_link = .{ .uri = try uri(arena, a), .name = try name(arena, a) } });
    }
    return out.items;
}

/// The file `a` with its content, where the agent takes that and it can be
/// had.
fn embedded(arena: Allocator, a: Attachment, takes: Takes, reader: ?Reader) Allocator.Error!?types.PromptBlock {
    const r = reader orelse return null;
    const mime = if (a.lines == null) imageType(a.path) else null;
    if (if (mime != null) !takes.image else !takes.embedded) return null;
    const all = try r.func(r.ctx, arena, a.path) orelse return null;
    if (mime) |m| {
        if (all.len == 0 or all.len > max_image) return null;
        return .{ .image = .{ .data = all, .mime = m, .uri = try uri(arena, a) } };
    }
    const part = if (a.lines) |l| between(all, l) else all;
    if (part.len > max_text or std.mem.findScalar(u8, part, 0) != null or !std.unicode.utf8ValidateSlice(part)) return null;
    return .{ .resource = .{ .uri = try uri(arena, a), .text = part } };
}

/// The lines `l` of `text` (1-based, the last included).
fn between(text: []const u8, l: [2]u64) []const u8 {
    var start: usize = 0;
    var end: usize = 0;
    var n: u64 = 0;
    while (n < l[1] and end < text.len) : (n += 1) {
        if (n + 1 == l[0]) start = end;
        end = if (std.mem.findScalarPos(u8, text, end, '\n')) |e| e + 1 else text.len;
    }
    return if (n < l[0]) "" else text[start..end];
}

/// The media type of the image file `p`, by its extension, of those the
/// agents' models read; null for another file.
pub fn imageType(p: []const u8) ?[]const u8 {
    const known = [_][2][]const u8{ .{ ".png", "image/png" }, .{ ".jpg", "image/jpeg" }, .{ ".jpeg", "image/jpeg" }, .{ ".gif", "image/gif" }, .{ ".webp", "image/webp" } };
    for (known) |k| if (std.ascii.eqlIgnoreCase(path.extension(p), k[0])) return k[1];
    return null;
}

/// The prompt as the transcript shows it: its text, then each attachment's
/// name on a line of its own after an `@`.
pub fn shown(arena: Allocator, text: []const u8, list: []const Attachment) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(arena, text);
    for (list) |a| {
        if (out.items.len != 0) try out.append(arena, '\n');
        try out.print(arena, "@{s}", .{try name(arena, a)});
    }
    return out.items;
}

test {
    _ = @import("_test/attachments.zig");
}
