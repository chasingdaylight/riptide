//! What an Agent tab's prompt carries besides its text (#539): references
//! to a file and its lines, added by Send Reference to Agent, listed above
//! the prompt until it is sent. Each goes as a `resource_link` block, which
//! every agent takes, its URI naming the lines as Zed's mentions do
//! (`file:///C:/src/main.zig#L3:5`; `crates/acp_thread/src/mention.rs`),
//! and shows in the user's message by its name, `main.zig (3:5)`.

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const types = rstd.acp.types;
const path = std.Io.Dir.path;

/// A file of the project, by its absolute path, and its lines (1-based,
/// the last included) where a selection gave them.
pub const Attachment = struct {
    path: []u8,
    lines: ?[2]u64 = null,

    fn same(self: Attachment, p: []const u8, lines: ?[2]u64) bool {
        if (!std.ascii.eqlIgnoreCase(self.path, p)) return false;
        const a = self.lines orelse return lines == null;
        const b = lines orelse return false;
        return a[0] == b[0] and a[1] == b[1];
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

    pub fn remove(self: *List, i: usize) void {
        if (i >= self.items.items.len) return;
        const a = self.items.orderedRemove(i);
        self.gpa.free(a.path);
    }

    pub fn clear(self: *List) void {
        for (self.items.items) |a| self.gpa.free(a.path);
        self.items.clearRetainingCapacity();
    }
};

/// The name shown for `a`: the file's name and its lines.
pub fn name(arena: Allocator, a: Attachment) Allocator.Error![]const u8 {
    const base = path.basename(a.path);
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

/// The prompt's blocks: its text, where there is some, then a link to
/// each attachment.
pub fn blocks(arena: Allocator, text: []const u8, list: []const Attachment) Allocator.Error![]const types.PromptBlock {
    var out: std.ArrayList(types.PromptBlock) = .empty;
    if (text.len != 0) try out.append(arena, .{ .text = text });
    for (list) |a| try out.append(arena, .{ .resource_link = .{ .uri = try uri(arena, a), .name = try name(arena, a) } });
    return out.items;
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
