//! Tests: the files as they were at the start, those changed, made and
//! deleted since, each with its diff, those ignored or binary not
//! followed; a file and a hunk put back through the Agent Changes view,
//! asked first; the start taken with an agent's tab.

const std = @import("std");
const frame_test = @import("../../_test/frame.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const Changes = @import("../Changes.zig");
const launch = @import("../launch.zig");
const changes_view = @import("../changes_view.zig");
const view_tabs = @import("../../view_tabs.zig");
const Profiles = @import("../../terminal/Profiles.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

const twelve = "1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n";

fn write(tmp: *std.testing.TmpDir, path: []const u8, data: []const u8) !void {
    try tmp.dir.writeFile(testing.io, .{ .sub_path = path, .data = data });
}

fn has(f: *Fixture, string: []const u8) bool {
    const root = f.h.state.rootBox() orelse return false;
    return harness.findString(root, string) != null;
}

test "ide agent changes: changed, made and deleted files since the start, the ignored and binary passed over" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try write(&tmp, ".gitignore", "*.log\n");
    try write(&tmp, "a.txt", twelve);
    try write(&tmp, "b.txt", "gone\n");
    try write(&tmp, "run.log", "x\n");
    try write(&tmp, "data.bin", "a\x00b");
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    var ch: Changes = .init(testing.allocator);
    defer ch.deinit();
    try testing.expectEqual(@as(usize, 0), (try ch.scan(testing.io, 0)).len);
    try ch.begin(testing.io, root);
    try testing.expectEqual(@as(usize, 0), (try ch.scan(testing.io, 0)).len);

    try write(&tmp, "a.txt", "one\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\ntwelve!\n");
    try tmp.dir.deleteFile(testing.io, "b.txt");
    try write(&tmp, "c.txt", "new\n");
    try write(&tmp, "run.log", "xy\n");
    try write(&tmp, "data.bin", "a\x00bc");
    // not looked at again within the second
    try testing.expectEqual(@as(usize, 0), (try ch.scan(testing.io, 500_000)).len);
    const fs = try ch.scan(testing.io, 1_000_000);
    try testing.expectEqual(@as(usize, 3), fs.len);
    try testing.expect(std.mem.endsWith(u8, fs[0].path, "a.txt") and fs[0].kind == .changed);
    try testing.expect(std.mem.endsWith(u8, fs[1].path, "b.txt") and fs[1].kind == .deleted);
    try testing.expect(std.mem.endsWith(u8, fs[2].path, "c.txt") and fs[2].kind == .added);
    // two hunks, as the Git Diff tab reads git's
    var hunks: usize = 0;
    for (fs[0].lines) |l| hunks += @intFromBool(l.kind == .hunk);
    try testing.expectEqual(@as(usize, 2), hunks);
    try testing.expectEqualStrings("@@ -1,4 +1,4 @@", fs[0].lines[0].text);

    // put back: the whole file, one hunk, a new file deleted
    try testing.expectEqualStrings(twelve, (try Changes.putBackText(a, fs[0], null)) orelse return error.TestUnexpectedResult);
    try testing.expectEqualStrings("1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\ntwelve!\n", (try Changes.putBackText(a, fs[0], 0)) orelse return error.TestUnexpectedResult);
    try testing.expect(try Changes.putBackText(a, fs[2], null) == null);
    try testing.expectEqualStrings("gone\n", (try Changes.putBackText(a, fs[1], null)) orelse return error.TestUnexpectedResult);
}

test "ide agent changes: the view lists them, a hunk and a file put back after asking" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try write(&tmp, "a.txt", twelve);
    try write(&tmp, "b.txt", "b\n");
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1400, .y = 1000 };
    f.frame.io = testing.io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    _ = try view_tabs.show(&f.frame, changes_view.name);
    for (0..2) |_| try f.step();
    try testing.expect(has(&f, "Changes are followed from the start of an agent's tab."));

    // an agent's tab starts them
    const found = [_]Profiles.Profile{.{ .name = "Fake Claude", .command = "claude", .agent = .claude }};
    f.frame.terminals.profiles.found = &found;
    _ = try launch.start(&f.frame, a, "Fake Claude");
    try testing.expect(f.frame.agent_changes.started);
    try write(&tmp, "a.txt", "one\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\ntwelve\n");
    try write(&tmp, "b.txt", "bb\n");
    f.frame.agent_changes.stale();
    for (0..2) |_| try f.step();
    try testing.expect(has(&f, "2 files changed since the agent's tab started."));
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    const a_path = f.frame.agent_changes.files[0].path;
    try testing.expect(std.mem.startsWith(u8, a_path, p.root) or std.mem.find(u8, a_path, tmp.sub_path[0..]) != null);

    // the second hunk of a.txt: asked, Yes
    try f.click(.left, try a.print("###agent_put_back_{s}_1", .{a_path}));
    try testing.expect(has(&f, "Put back the hunk of a.txt?"));
    try f.popupKey(.@"return");
    const after = try tmp.dir.readFileAlloc(testing.io, "a.txt", a, .limited(1 << 10));
    try testing.expectEqualStrings("one\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n", after);

    // b.txt whole: No keeps it, Yes puts it back
    f.frame.agent_changes.stale();
    for (0..2) |_| try f.step();
    const b_path = f.frame.agent_changes.files[1].path;
    try f.click(.left, try a.print("###agent_put_back_{s}", .{b_path}));
    try testing.expect(has(&f, "Put back b.txt?"));
    try f.popupKey(.esc);
    try testing.expectEqualStrings("bb\n", try tmp.dir.readFileAlloc(testing.io, "b.txt", a, .limited(1 << 10)));
    try f.click(.left, try a.print("###agent_put_back_{s}", .{b_path}));
    try f.popupKey(.@"return");
    try testing.expectEqualStrings("b\n", try tmp.dir.readFileAlloc(testing.io, "b.txt", a, .limited(1 << 10)));
    try testing.expect(f.frame.agent_changes.asking == null);
}
