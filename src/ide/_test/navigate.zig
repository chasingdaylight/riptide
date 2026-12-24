//! Tests: going to a definition, the list of references, a rename, the
//! Symbols view's outline and the palette's symbols, from the fake language
//! server `zig build test` builds.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const fake_project = @import("fake_project.zig");
const frame_test = @import("frame.zig");
const palette_items = @import("../palette_items.zig");
const text_view = @import("../text_view.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;
const waitFor = fake_project.waitFor;

const source = "const alpha = 1;\nfn beta() void {\n    _ = alpha + alpha;\n}\n";
/// The first `alpha` of the third line.
const use = 42;

fn cursor(f: *Fixture, path: []const u8) !u64 {
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    return doc.buf.primarySelection().cursor;
}

fn answered(f: *Fixture) bool {
    return f.frame.assist.nav.pending == null;
}

fn listed(f: *Fixture) bool {
    return f.frame.lister.open and f.frame.assist.nav.items.len != 0;
}

fn outlined(f: *Fixture) bool {
    return f.frame.assist.outline.symbols.len != 0;
}

fn renamed(f: *Fixture) bool {
    return std.mem.startsWith(u8, f.frame.status, "Renamed");
}

fn symbolsCame(f: *Fixture) bool {
    for (f.frame.assist.symbols.items) |items| if (items.len != 0) return true;
    return false;
}

test "ide navigate: definition, references, rename, outline and symbols" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    const path = try fake_project.open(&f, a, &tmp, "a.zig", source);
    try f.step();
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("alpha", source[use .. use + 5]);

    // F12 on a use goes to the name's definition
    try doc.buf.setSelections(&.{.at(use + 2)}, 0);
    try f.key(.f12, 0);
    try waitFor(&f, answered);
    try f.step();
    try testing.expectEqual(@as(u64, 6), try cursor(&f, path));

    // Shift+F12 lists its three places, each going there
    try f.key(.f12, m.shift);
    try waitFor(&f, listed);
    const items = f.frame.assist.nav.items;
    try testing.expectEqual(@as(usize, 3), items.len);
    try testing.expectEqualStrings("a.zig:1", items[0].name);
    try testing.expectEqualStrings("const alpha = 1;", items[0].detail);
    try testing.expectEqualStrings("find_code_location", items[2].command);
    try testing.expect(std.mem.endsWith(u8, items[2].string, "a.zig:3:17"));
    try testing.expectEqual(items.ptr, (try palette_items.of(&f.frame, a)).ptr);
    try f.key(.esc, 0);
    try testing.expect(!f.frame.lister.open);

    // the Symbols view's outline has its declarations
    try waitFor(&f, outlined);
    const symbols = f.frame.assist.outline.symbols;
    try testing.expectEqual(@as(usize, 2), symbols.len);
    try testing.expectEqualStrings("alpha", symbols[0].name);
    try testing.expectEqualStrings("beta", symbols[1].name);

    // the palette lists the workspace's symbols for what is typed
    try f.key(.p, m.ctrl | m.shift);
    try testing.expect(f.frame.lister.open);
    try f.typeText("be");
    try waitFor(&f, symbolsCame);
    var found = false;
    for (try palette_items.of(&f.frame, a)) |it| {
        if (std.mem.eql(u8, it.name, "beta") and std.mem.endsWith(u8, it.string, "a.zig:2:4")) found = true;
    }
    try testing.expect(found);
    try f.key(.esc, 0);

    // F2 opens the row with the word; what is typed renames every use
    try doc.buf.setSelections(&.{.at(use)}, 0);
    try f.key(.f2, 0);
    const st = try f.frame.panel_frame.states.get(text_view.TabState, tab.id);
    try testing.expect(st.query.open and st.query.kind == .rename);
    try testing.expectEqualStrings("alpha", st.query.text());
    try f.frame.queue.push("rename_symbol", .{ .tab = tab.id, .string = "omega" });
    try waitFor(&f, renamed);
    try testing.expectEqualStrings("const omega = 1;\nfn beta() void {\n    _ = omega + omega;\n}\n", try fake_project.textOf(a, &f, path));
    try testing.expectEqualStrings("Renamed in 1 file", f.frame.status);
}

test "ide navigate: a reference in a file not open has its line and column" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1200, .y = 900 };
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "b.zig", .data = "\n    /* \u{e9} */ use(alpha); alpha\r\n" });
    const path = try fake_project.open(&f, a, &tmp, "a.zig", source);
    try f.step();
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    try doc.buf.setSelections(&.{.at(use)}, 0);
    try f.key(.f12, m.shift);
    try waitFor(&f, listed);
    const items = f.frame.assist.nav.items;
    try testing.expectEqual(@as(usize, 5), items.len);
    try testing.expectEqualStrings("const alpha = 1;", items[0].detail);
    for (items[3..], [_][]const u8{ "b.zig:2:18", "b.zig:2:26" }) |it, at| {
        try testing.expectEqualStrings("b.zig:2", it.name);
        try testing.expectEqualStrings("/* \u{e9} */ use(alpha); alpha", it.detail);
        try testing.expect(std.mem.endsWith(u8, it.string, at));
    }
}
