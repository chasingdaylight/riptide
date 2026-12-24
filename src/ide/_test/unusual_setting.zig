//! Tests: which unusual characters are marked, read from the user file,
//! set in User Settings and written back; and what counts as comments,
//! strings and prose in C, Zig and Markdown.

const std = @import("std");
const text = @import("rstd").text;
const code_colors = @import("../code_colors.zig");
const documents = @import("../documents.zig");
const frame_test = @import("frame.zig");
const unusual_setting = @import("../unusual_setting.zig");

const testing = std.testing;
const Marking = unusual_setting.Marking;

test "ide unusual setting: read, written, and relaxed by default" {
    const gpa = testing.allocator;
    try testing.expectEqual(Marking.relaxed, try unusual_setting.read(gpa, ""));
    try testing.expectEqual(Marking.relaxed, try unusual_setting.read(gpa, "unusual_characters: some\n"));
    for (std.enums.values(Marking)) |m| {
        const out = try unusual_setting.write(gpa, m);
        defer gpa.free(out);
        try testing.expectEqual(m == .relaxed, out.len == 0);
        try testing.expectEqual(m, try unusual_setting.read(gpa, out));
    }
}

test "ide unusual setting: set in User Settings" {
    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    for (0..3) |_| try f.step();
    try f.frame.queue.push("edit_user_theme", .{});
    for (0..3) |_| try f.step();
    try f.click(.left, "###unusual_characters_misleading");
    try testing.expectEqual(Marking.misleading, f.frame.unusual_marking);
    const out = try f.frame.userText(testing.allocator);
    defer testing.allocator.free(out);
    try testing.expectEqual(Marking.misleading, try unusual_setting.read(testing.allocator, out));
}

/// Checks that of the letters of `src`, the capital ones alone are in
/// comments, strings or prose.
fn check(path: []const u8, src: []const u8) !void {
    var docs: documents.Documents = .init(testing.allocator);
    defer docs.deinit();
    const d = try docs.adopt(path, try testing.allocator.dupe(u8, src));
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const p = code_colors.prose(d) orelse return error.NoProse;
    const ranges = try p.ranges(p.ctx, arena.allocator(), &d.buf, .{ .min = 0, .max = d.buf.len() });
    for (src, 0..) |c, at| if (std.ascii.isAlphabetic(c)) {
        const in = for (ranges) |r| {
            if (r.min <= at and at < r.max) break true;
        } else false;
        testing.expectEqual(std.ascii.isUpper(c), in) catch |err| {
            std.debug.print("{s}: at {d}, {s}\n", .{ path, at, src[at..] });
            return err;
        };
    };
}

test "ide unusual setting: comments, strings and prose" {
    try check("a.c", "#include \"A.H\"\nint f(void) { return 'A'; } // DONE\nconst char *s = \"A \\\\ B\"; /* A\nB */\n");
    try check("a.zig", "//! TOP\n/// DOC\nconst @\"q\" = \"A\\\\B\"; // C\nconst c = 'A';\nconst m =\n    \\\\LINE\n;\n");
    try check("a.md", "# HEAD\n\nPLAIN *SLANTED* `CODE`\n\n> ```ZIG\n> const x = 1; // DONE\n> ```\n\n```UNKNOWN\nCONST\n```\n");
    var docs: documents.Documents = .init(testing.allocator);
    defer docs.deinit();
    try testing.expect(code_colors.prose(try docs.adopt("a.txt", try testing.allocator.dupe(u8, "x"))) == null);
}
