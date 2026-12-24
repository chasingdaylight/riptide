//! Tests: the projects the user trusts (#588): the list in the user's
//! file, the shield that asks before it changes it, and a project's own
//! file that cannot.

const std = @import("std");
const frame_test = @import("frame.zig");
const harness = @import("../../ui/core/_test/harness.zig");
const project = @import("../../project/__root__.zig");
const trust = @import("../trust.zig");
const trust_button = @import("../trust_button.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

fn has(f: *Fixture, string: []const u8) bool {
    const root = f.h.state.rootBox() orelse return false;
    return harness.findString(root, string) != null;
}

/// Opens the project of `tmp`'s folder, whose file says `text`, in `f`,
/// whose user's file is in that folder too.
fn openProject(f: *Fixture, tmp: *testing.TmpDir, a: std.mem.Allocator, text: []const u8) !void {
    try tmp.dir.writeFile(testing.io, .{ .sub_path = project.Settings.file_name, .data = text });
    f.h.size = .{ .x = 1000, .y = 600 };
    f.frame.io = testing.io;
    f.frame.user_path = try a.print(".zig-cache/tmp/{s}/test.riptide_user", .{tmp.sub_path});
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    for (0..3) |_| try f.step();
}

test "ide trust: the list read and written, absolute paths only, one of each" {
    var t: trust.Trust = .init(testing.allocator);
    defer t.deinit();
    try t.read(
        \\trusted_projects: { "C:/work/app/default.riptide_project", "c:\\Work\\App\\default.riptide_project", "app/default.riptide_project", "D:/x/../y/default.riptide_project" }
        \\
    );
    try testing.expectEqual(2, t.files.items.len);
    try testing.expect(t.has("C:\\WORK\\app\\default.riptide_project"));
    try testing.expect(t.has("D:/y/default.riptide_project"));
    try testing.expect(!t.has("C:/work/app2/default.riptide_project"));
    const text = try t.write(testing.allocator);
    defer testing.allocator.free(text);
    var again: trust.Trust = .init(testing.allocator);
    defer again.deinit();
    try again.read(text);
    try testing.expectEqual(2, again.files.items.len);
    try testing.expectEqualStrings("C:/work/app/default.riptide_project", again.files.items[0]);
    again.remove("c:/work/app/default.riptide_project");
    try testing.expectEqual(1, again.files.items.len);
    try again.read("theme: x\n");
    const none = try again.write(testing.allocator);
    defer testing.allocator.free(none);
    try testing.expectEqualStrings("", none);
}

test "ide trust: the shield asks first, and Yes changes the user's file at once" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try openProject(&f, &tmp, a, "");
    try testing.expect(!trust.trusted(&f.frame));

    // the tooltip shows over the shield, which it leaves uncovered
    const shield = try f.center(trust_button.key);
    try f.h.moveMouse(shield.x, shield.y);
    for (0..3) |_| try f.step();
    try testing.expect(has(&f, "Click to trust this project."));
    try testing.expect((f.h.state.tooltip_root orelse return error.TestUnexpectedResult).rect.max.y < shield.y);

    // No leaves it
    try f.click(.left, trust_button.key);
    try f.step();
    try testing.expect(has(&f, "Trust this project?"));
    try testing.expect(!trust.trusted(&f.frame));
    try f.popupKey(.esc);
    try testing.expect(f.frame.trust.asked == null and !trust.trusted(&f.frame));

    // Yes trusts it, and the file says so
    try f.click(.left, trust_button.key);
    try f.step();
    try f.click(.left, "Yes###popup_yes");
    // which lets agents do nothing yet (#683), so no X
    try testing.expect(trust.trusted(&f.frame) and !trust.controlAllowed(&f.frame));
    try testing.expect(trust.allowance(&f.frame) == null and !trust_button.open(&f.frame));
    f.frame.mcp.allow_control = true;
    try testing.expect(trust.controlAllowed(&f.frame) and trust_button.open(&f.frame));
    const written = try tmp.dir.readFileAlloc(testing.io, "test.riptide_user", a, .limited(1 << 20));
    var kept: trust.Trust = .init(testing.allocator);
    defer kept.deinit();
    try kept.read(written);
    try testing.expectEqual(1, kept.files.items.len);
    try testing.expectEqualStrings(f.frame.trust.files.items[0], kept.files.items[0]);

    // the list edited in the file meanwhile is kept, but for this project
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "test.riptide_user", .data = try std.mem.concat(a, u8, &.{ "trusted_projects: { \"C:/other/default.riptide_project\", \"", kept.files.items[0], "\" }\n" }) });
    try f.click(.left, trust_button.key);
    try f.step();
    try testing.expect(has(&f, "Stop trusting this project?"));
    try testing.expect(trust.trusted(&f.frame));
    try f.click(.left, "Yes###popup_yes");
    try testing.expect(!trust.trusted(&f.frame));
    try testing.expectEqual(1, f.frame.trust.files.items.len);
    try testing.expect(f.frame.trust.has("C:/other/default.riptide_project"));
}

test "ide trust: the settings are turned on in User Settings only while a trusted project is open" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try openProject(&f, &tmp, a, "");
    f.h.size = .{ .x = 1200, .y = 1100 };
    try f.frame.queue.push("edit_user_theme", .{});
    for (0..3) |_| try f.step();

    // not trusted: they stay off, and the window says why
    try f.click(.left, "###agents_control_debugger");
    try f.click(.left, "###agents_run_commands");
    try testing.expect(trust.allowance(&f.frame) == null);
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "Trust this project first"));

    // trusted: each is turned on by itself
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    const file = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, try p.settingsPath(a), a);
    try f.frame.trust.add(file);
    try testing.expect(trust.trusted(&f.frame) and trust.allowance(&f.frame) == null);
    try f.click(.left, "###agents_control_debugger");
    try testing.expectEqualStrings("control the debugger", trust.allowance(&f.frame) orelse "");
    try f.click(.left, "###agents_run_commands");
    try testing.expectEqualStrings("run commands and control the debugger", trust.allowance(&f.frame) orelse "");

    // no longer trusted: one that is on is turned off all the same
    f.frame.trust.remove(file);
    try f.click(.left, "###agents_run_commands");
    try testing.expectEqualStrings("control the debugger", trust.allowance(&f.frame) orelse "");
}

test "ide trust: a question about a project no longer open is withdrawn" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var other = testing.tmpDir(.{});
    defer other.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try openProject(&f, &tmp, a, "");
    try trust.ask(&f.frame);
    try f.step();
    try testing.expect(has(&f, "Trust this project?"));
    try openProject(&f, &other, a, "");
    try testing.expect(f.frame.trust.asked == null);
    try testing.expectEqual(0, f.frame.trust.files.items.len);
}

test "ide trust: a project's file cannot let its agents act, and the window says so" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try openProject(&f, &tmp, arena.allocator(), "agents_control_debugger: 1\nagents_run_commands: 1\ntrusted_projects: { \"C:/x/default.riptide_project\" }\n");
    try testing.expect(!trust.trusted(&f.frame) and !trust.controlAllowed(&f.frame));
    try testing.expectEqual(0, f.frame.trust.files.items.len);
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "Ignored: "));
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    try testing.expectEqual(.said, p.settings.agent_settings);
    // not written again
    const text = try p.settings.write(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expect(std.mem.find(u8, text, "agents_") == null);
    // turned off there, it says nothing
    var off = try project.Settings.read(testing.allocator, "agents_run_commands: false\nagents_control_debugger: 0\n");
    defer off.deinit();
    try testing.expectEqual(.none, off.agent_settings);
}
