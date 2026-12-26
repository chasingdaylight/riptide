//! Tests: the projects the user trusts (#588): the list in the user's
//! file, with what each one's agents may do (#685), the shield that asks
//! before it changes it, and a project's own file that cannot.

const std = @import("std");
const frame_test = @import("frame.zig");
const metadesk = @import("rstd").metadesk;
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
    try testing.expectEqual(2, t.projects.items.len);
    try testing.expect(t.has("C:\\WORK\\app\\default.riptide_project"));
    try testing.expect(t.has("D:/y/default.riptide_project"));
    try testing.expect(!t.has("C:/work/app2/default.riptide_project"));
    const text = try t.write(testing.allocator);
    defer testing.allocator.free(text);
    var again: trust.Trust = .init(testing.allocator);
    defer again.deinit();
    try again.read(text);
    try testing.expectEqual(2, again.projects.items.len);
    try testing.expectEqualStrings("C:/work/app/default.riptide_project", again.projects.items[0].file);
    again.remove("c:/work/app/default.riptide_project");
    try testing.expectEqual(1, again.projects.items.len);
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
    // which lets agents do nothing yet (#683)
    try testing.expect(trust.trusted(&f.frame) and trust.words(trust.allowed(&f.frame)) == null);
    try f.h.moveMouse(shield.x, shield.y);
    for (0..3) |_| try f.step();
    try testing.expect(has(&f, "This project is trusted. RIPTIDE still asks before an agent acts, until you turn that off in User Settings."));
    try testing.expect(try trust.set(&f.frame, .control, true, a));
    try testing.expect(trust.controlAllowed(&f.frame));
    for (0..2) |_| try f.step();
    try testing.expect(has(&f, "This project is trusted: agents control the debugger without asking."));
    const written = try tmp.dir.readFileAlloc(testing.io, "test.riptide_user", a, .limited(1 << 20));
    var kept: trust.Trust = .init(testing.allocator);
    defer kept.deinit();
    try kept.read(written);
    try testing.expectEqual(1, kept.projects.items.len);
    try testing.expectEqualStrings(f.frame.trust.projects.items[0].file, kept.projects.items[0].file);

    // the list edited in the file meanwhile is kept, but for this project
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "test.riptide_user", .data = try std.mem.concat(a, u8, &.{ "trusted_projects: { \"C:/other/default.riptide_project\", \"", kept.projects.items[0].file, "\" }\n" }) });
    try f.click(.left, trust_button.key);
    try f.step();
    try testing.expect(has(&f, "Stop trusting this project?"));
    try testing.expect(trust.trusted(&f.frame));
    try f.click(.left, "Yes###popup_yes");
    try testing.expect(!trust.trusted(&f.frame));
    try testing.expectEqual(1, f.frame.trust.projects.items.len);
    try testing.expect(f.frame.trust.has("C:/other/default.riptide_project"));
}

test "ide trust: each project keeps its own settings, or all of them share one" {
    var t: trust.Trust = .init(testing.allocator);
    defer t.deinit();
    try t.read(
        \\agents_run_commands: 1
        \\agents_every_trusted_project: 1
        \\trusted_projects: { "C:/a/default.riptide_project": { agents_control_debugger: true }, "C:/b/default.riptide_project" }
        \\
    );
    // shared, and each one's own kept meanwhile
    const run: trust.Allow = .{ .commands = true };
    const control: trust.Allow = .{ .control = true };
    try testing.expectEqual(run, t.allowed("C:/a/default.riptide_project"));
    try testing.expectEqual(run, t.allowed("C:/b/default.riptide_project"));
    try testing.expectEqual(trust.Allow{}, t.allowed("C:/c/default.riptide_project"));
    const text = try t.write(testing.allocator);
    defer testing.allocator.free(text);
    var again: trust.Trust = .init(testing.allocator);
    defer again.deinit();
    try again.read(text);
    try testing.expect(again.every);
    try testing.expectEqual(run, again.shared);
    again.every = false;
    try testing.expectEqual(control, again.allowed("C:/a/default.riptide_project"));
    try testing.expectEqual(trust.Allow{}, again.allowed("C:/b/default.riptide_project"));

    // trusted anew, it starts with both off
    again.remove("C:/a/default.riptide_project");
    try again.add("C:/a/default.riptide_project", .{});
    try testing.expectEqual(trust.Allow{}, again.allowed("C:/a/default.riptide_project"));
}

test "ide trust: whatever each project's settings are, they and what follows them read back" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const all = [_]trust.Allow{ .{}, .{ .commands = true }, .{ .control = true }, .{ .commands = true, .control = true } };
    for (all) |x| for (all) |y| {
        var t: trust.Trust = .init(testing.allocator);
        defer t.deinit();
        try t.add("C:/a b/default.riptide_project", x);
        try t.add("C:/b/default.riptide_project", y);
        for (0..2) |_| {
            const text = try std.mem.concat(a, u8, &.{ try t.write(a), "renderer: software\n" });
            errdefer std.debug.print("{s}", .{text});
            var again: trust.Trust = .init(testing.allocator);
            defer again.deinit();
            try again.read(text);
            try testing.expectEqual(t.projects.items.len, again.projects.items.len);
            for (t.projects.items, again.projects.items) |p, q| {
                try testing.expectEqualStrings(p.file, q.file);
                try testing.expectEqual(p.allow, q.allow);
            }
            const parsed = try metadesk.parseText(a, "", text);
            try testing.expect(parsed.root.childFromString("renderer") != null);
            // then with the second alone
            t.remove("C:/a b/default.riptide_project");
        }
    };
}

test "ide trust: a file from before #685: the two go to the projects listed, not to later ones" {
    var t: trust.Trust = .init(testing.allocator);
    defer t.deinit();
    try t.read("agents_control_debugger: 1\nagents_run_commands: 0\ntrusted_projects: { \"C:/a/default.riptide_project\", \"C:/b/default.riptide_project\": { agents_control_debugger: 0 } }\n");
    try testing.expect(!t.every);
    try t.add("C:/c/default.riptide_project", .{});
    try testing.expectEqual(trust.Allow{ .control = true }, t.allowed("C:/a/default.riptide_project"));
    try testing.expectEqual(trust.Allow{}, t.allowed("C:/b/default.riptide_project"));
    try testing.expectEqual(trust.Allow{}, t.allowed("C:/c/default.riptide_project"));
    const text = try t.write(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expect(std.mem.startsWith(u8, text, trust.setting));
    try t.read(text);
    try testing.expectEqual(trust.Allow{ .control = true }, t.allowed("C:/a/default.riptide_project"));
    try testing.expectEqual(trust.Allow{}, t.allowed("C:/c/default.riptide_project"));
}

test "ide trust: User Settings turns them on for the trusted project open, or for every one" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try openProject(&f, &tmp, a, "");
    f.h.size = .{ .x = 1200, .y = 1140 };
    try f.frame.queue.push("edit_user_theme", .{});
    for (0..3) |_| try f.step();
    const t = &f.frame.trust;

    // not trusted: they stay off, and the window says why
    for ([_][]const u8{ "###agents_control_debugger", "###agents_run_commands", "###agents_every_trusted_project" }) |key| {
        f.frame.setStatus("");
        try f.click(.left, key);
        try testing.expect(std.mem.startsWith(u8, f.frame.status, "Trust this project first"));
    }
    try testing.expect(!t.every and trust.words(t.shared) == null);

    // trusted: each is turned on by itself, there alone, and the file has it
    const other = "C:/other/default.riptide_project";
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    const file = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, try p.settingsPath(a), a);
    try t.add(file, .{});
    try t.add(other, .{});
    try testing.expect(trust.words(trust.allowed(&f.frame)) == null);
    try f.click(.left, "###agents_control_debugger");
    try testing.expectEqualStrings("control the debugger", trust.words(trust.allowed(&f.frame)) orelse "");
    try testing.expectEqualStrings("Agents control the debugger without asking in this project", f.frame.status);
    try testing.expectEqual(trust.Allow{}, t.allowed(other));
    var kept: trust.Trust = .init(testing.allocator);
    defer kept.deinit();
    try kept.read(try tmp.dir.readFileAlloc(testing.io, "test.riptide_user", a, .limited(1 << 20)));
    try testing.expectEqual(trust.Allow{ .control = true }, kept.allowed(file));

    // in every trusted project, from those of the one open
    try f.click(.left, "###agents_every_trusted_project");
    try testing.expectEqual(trust.Allow{ .control = true }, t.allowed(other));
    try f.click(.left, "###agents_run_commands");
    try testing.expectEqual(trust.Allow{ .control = true, .commands = true }, t.allowed(other));
    try testing.expectEqualStrings("Agents run commands and control the debugger without asking in every trusted project", f.frame.status);

    // the question before another is trusted says so
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "test.riptide_user", .data = "agents_every_trusted_project: 1\nagents_run_commands: 1\nagents_control_debugger: 1\ntrusted_projects: { \"C:/other/default.riptide_project\" }\n" });
    _ = try f.frame.rereadUserFile();
    try testing.expect(!trust.controlAllowed(&f.frame));
    try trust.ask(&f.frame);
    try f.step();
    try testing.expect(harness.findString(f.h.state.rootBox() orelse return error.TestUnexpectedResult, "Trust this project?") != null);
    try f.popupKey(.esc);

    // no longer trusted: one that is on is turned off all the same, not on again
    try f.click(.left, "###agents_run_commands");
    try testing.expectEqual(trust.Allow{ .control = true }, t.shared);
    try f.click(.left, "###agents_run_commands");
    try testing.expectEqual(trust.Allow{ .control = true }, t.shared);

    // each its own again
    try f.click(.left, "###agents_every_trusted_project");
    try testing.expect(!t.every);
    try testing.expectEqual(trust.Allow{}, t.allowed(other));
}

test "ide trust: a switch keeps what was edited in the user's file meanwhile" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try openProject(&f, &tmp, a, "");
    try trust.ask(&f.frame);
    try f.step();
    try f.click(.left, "Yes###popup_yes");
    try testing.expect(try trust.set(&f.frame, .commands, true, a));
    // turned off, and another project trusted, in the file
    const file = f.frame.trust.projects.items[0].file;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "test.riptide_user", .data = try a.print("trusted_projects: {{ \"{s}\", \"C:/other/default.riptide_project\" }}\n", .{file}) });
    try testing.expect(try trust.set(&f.frame, .control, true, a));
    try testing.expectEqual(trust.Allow{ .control = true }, trust.allowed(&f.frame));
    try testing.expectEqual(2, f.frame.trust.projects.items.len);
    // no longer trusted there: nothing is turned on
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "test.riptide_user", .data = "" });
    try testing.expect(!try trust.set(&f.frame, .commands, true, a));
    try testing.expect(!trust.trusted(&f.frame));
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
    try testing.expectEqual(0, f.frame.trust.projects.items.len);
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
    try testing.expectEqual(0, f.frame.trust.projects.items.len);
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
    var every = try project.Settings.read(testing.allocator, "agents_every_trusted_project: 1\n");
    defer every.deinit();
    try testing.expectEqual(.found, every.agent_settings);
}
