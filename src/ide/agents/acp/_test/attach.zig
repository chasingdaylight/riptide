//! Tests: Attach File to Agent from the lister, and the clipboard's image
//! attached by the command and by a paste, sent as the agent takes them.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("../../../_test/frame.zig");
const Connection = @import("../Connection.zig");
const attach = @import("../attach.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;

fn ready(f: *Fixture) !*Connection {
    for (0..500) |_| {
        try f.step();
        const t = f.frame.acp.tabs.items;
        if (t.len != 0) if (t[0].conn) |c| if (c.state == .ready and !c.session.running) return c;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn picture(gpa: Allocator) Allocator.Error!?[]u8 {
    return try gpa.dupe(u8, "\x89PNG");
}

test "ide agents acp attach: a file from the lister, and the clipboard's image" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "a.txt", .data = "on disk\n" });
    const root = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    const cwd = try std.process.currentPathAlloc(testing.io, a);
    const exe = try std.Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_acp_exe });
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 900, .y = 700 };
    f.frame.io = testing.io;
    try f.frame.acp.profiles.own.append(gpa, .{ .name = try gpa.dupe(u8, "Fake"), .command = try gpa.dupe(u8, exe) });
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try f.frame.queue.push("new_agent_session", .{});
    var c = try ready(&f);
    const tab = f.frame.acp.tabs.items[0].tab;

    try f.frame.queue.push("attach_file_to_agent", .{ .tab = tab });
    try f.step();
    try testing.expect(f.frame.lister.open);
    const list = try attach.items(&f.frame, a);
    try testing.expectEqualStrings("a.txt", list[0].name);
    f.frame.lister.open = false;
    try f.frame.queue.push(list[0].command, .{ .tab = tab, .string = list[0].string });
    f.frame.clipboard_has_text = false;
    f.frame.clipboard_has_image = true;
    f.frame.clipboard_image = picture;
    try f.frame.queue.push("attach_clipboard_image_to_agent", .{ .tab = tab });
    for (0..4) |_| try f.step();
    const e = f.frame.acp.of(tab) orelse return error.NoAgent;
    try testing.expectEqual(2, e.attachments.items.items.len);

    // a paste into the prompt with no text to paste attaches the image too
    const p = try f.center(try a.print("###agent_prompt_{d}", .{tab}));
    try f.h.moveMouse(p.x, p.y);
    try f.step();
    try f.h.press(.left);
    try f.h.release(.left);
    for (0..2) |_| try f.step();
    try f.frame.queue.push("paste", .{});
    for (0..4) |_| try f.step();
    try testing.expectEqual(3, e.attachments.items.items.len);

    try f.key(.@"return", 0);
    c = try ready(&f);
    try testing.expectEqual(0, e.attachments.items.items.len);
    const m = c.session.messages.items;
    try testing.expectEqualStrings("@a.txt\n@image 1\n@image 2", m[m.len - 2].text.items);
    const said = m[m.len - 1].text.items;
    try testing.expect(std.mem.startsWith(u8, said, "resource file:///"));
    try testing.expect(std.mem.endsWith(u8, said, "/a.txt on disk\n\nimage image/png - 8\nimage image/png - 8\n"));
}
