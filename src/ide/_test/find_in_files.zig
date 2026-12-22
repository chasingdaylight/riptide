//! Tests: Find in Files on a test's own folder, an open file searched as
//! edited, its options and the files' patterns, and replacing one match
//! and then all, each file's replacements one step of its history.

const std = @import("std");
const rstd = @import("rstd");
const file_edits = @import("../file_edits.zig");
const find_in_files = @import("../find_in_files.zig");
const find_view = @import("../find_view.zig");
const frame_test = @import("frame.zig");

const Allocator = std.mem.Allocator;
const testing = std.testing;
const Fixture = frame_test.Fixture;

fn run(f: *Fixture, name: []const u8, string: []const u8) !void {
    try f.frame.queue.push(name, .{ .string = string });
    try f.step();
}

/// The matches found in each file, by the file's name, sorted.
fn counts(f: *Fixture, a: Allocator) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    const names = try a.alloc([]const u8, f.frame.find.files.len);
    for (f.frame.find.files, names) |file, *n| n.* = try a.print("{s}:{d}", .{ std.Io.Dir.path.basename(file.path), file.hits.len });
    std.mem.sort([]const u8, names, {}, struct {
        fn lt(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lt);
    for (names) |n| {
        if (out.items.len != 0) try out.append(a, ' ');
        try out.appendSlice(a, n);
    }
    return out.items;
}

fn textOf(a: Allocator, f: *Fixture, path: []const u8) ![]const u8 {
    const d = try file_edits.openDocument(&f.frame, a, testing.io, path) orelse return error.TestUnexpectedResult;
    return d.buf.slice(a, .{ .min = 0, .max = d.buf.len() });
}

test "ide find in files: options, patterns of files, and replacing" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.createDirPath(io, "sub");
    try tmp.dir.createDirPath(io, "zig-out");
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "const foo = 1;\nconst Foo = foo + 2;\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "sub/b.zig", .data = "foo()\nfoobar\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "zig-out/c.zig", .data = "foo\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "notes.txt", .data = "foo\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try run(&f, "open_project", root);
    const a_path = try std.Io.Dir.path.join(a, &.{ root, "a.zig" });
    const b_path = try std.Io.Dir.path.join(a, &.{ root, "sub", "b.zig" });
    try run(&f, "open", a_path);
    // an edit not saved is searched
    const doc = f.frame.documents.find(a_path) orelse return error.TestUnexpectedResult;
    var edit = [_]rstd.text.Replacement{.{ .range = .{ .min = 0, .max = 0 }, .text = "// foo\n" }};
    try testing.expect(try file_edits.apply(doc, &edit));

    // the build's folder is left out at first
    try run(&f, "find_in_files", "foo");
    try testing.expectEqualStrings("a.zig:4 b.zig:2 notes.txt:1", try counts(&f, a));
    try testing.expectEqualStrings("7 matches in 3 files", f.frame.status);
    const hit = f.frame.find.files[0].hits[0];
    try testing.expectEqual(@as(u32, 1), hit.line);
    try testing.expectEqualStrings("foo", hit.text[hit.start..hit.end]);
    try run(&f, "toggle_find_match_case", "");
    try testing.expectEqualStrings("a.zig:3 b.zig:2 notes.txt:1", try counts(&f, a));
    try run(&f, "toggle_find_whole_word", "");
    try testing.expectEqualStrings("a.zig:3 b.zig:1 notes.txt:1", try counts(&f, a));
    try run(&f, "find_include", "*.zig");
    try testing.expectEqualStrings("a.zig:3 b.zig:1", try counts(&f, a));
    // the exclusions replace the default
    try run(&f, "find_exclude", "sub/");
    try testing.expectEqualStrings("a.zig:3 c.zig:1", try counts(&f, a));
    // none, as the query row gives it
    try find_in_files.answer(&f.frame, .find_exclude, "");
    try testing.expectEqualStrings("a.zig:3 b.zig:1 c.zig:1", try counts(&f, a));
    try run(&f, "find_exclude", "zig-out/");

    // a pattern, and one that is not
    try run(&f, "toggle_find_pattern", "");
    try run(&f, "find_in_files", "fo+%(");
    try testing.expectEqualStrings("b.zig:1", try counts(&f, a));
    try run(&f, "find_in_files", "[a");
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "Not a pattern"));
    try run(&f, "toggle_find_pattern", "");
    try run(&f, "find_in_files", "foo");

    // the match selected, then the rest
    try run(&f, "replace_all_in_files", "");
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "Type the replacement first"));
    try run(&f, "replace_in_files", "bar");
    try f.frame.queue.push("find_in_files", .{});
    try f.step();
    try f.step();
    const tab = find: {
        var it: ?*@import("../../ui/panels/Panel.zig") = f.frame.tree.root;
        while (it) |p| : (it = p.nextPre(f.frame.tree.root)) for (p.tabs.items) |t| {
            if (std.mem.eql(u8, t.view, find_view.name)) break :find t;
        };
        return error.TestUnexpectedResult;
    };
    const st = try f.frame.panel_frame.states.get(find_view.TabState, tab.id);
    try testing.expect(st.query.open);
    try f.key(.esc, 0);
    const rows = try find_view.rows(a, &f.frame.find);
    const first = for (rows, 1..) |r, i| {
        if (r.hit != null and std.mem.endsWith(u8, f.frame.find.files[r.file].path, "a.zig")) break i;
    } else return error.TestUnexpectedResult;
    st.cursor[1] = @intCast(first);
    try run(&f, "replace_match", "");
    try testing.expectEqualStrings("// bar\nconst foo = 1;\nconst Foo = foo + 2;\n", try textOf(a, &f, a_path));
    try testing.expectEqualStrings("a.zig:2 b.zig:1", try counts(&f, a));
    try run(&f, "replace_all_in_files", "");
    try testing.expectEqualStrings("Replaced 3", f.frame.status);
    try testing.expectEqualStrings("// bar\nconst bar = 1;\nconst Foo = bar + 2;\n", try textOf(a, &f, a_path));
    // a file not open is opened, its change not saved
    try testing.expectEqualStrings("bar()\nfoobar\n", try textOf(a, &f, b_path));
    try testing.expectEqualStrings("foo()\nfoobar\n", try tmp.dir.readFileAlloc(io, "sub/b.zig", a, .limited(100)));
    try testing.expectEqual(@as(usize, 0), f.frame.find.count);
    // one step undoes a file's replacements
    try testing.expect(try doc.buf.undo());
    try testing.expectEqualStrings("// bar\nconst foo = 1;\nconst Foo = foo + 2;\n", try textOf(a, &f, a_path));
}
