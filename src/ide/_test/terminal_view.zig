//! Tests: the Terminal view on a pty of the test's own, which starts no
//! program: the shell's output on the screen, the keys and pasted text
//! written to it, Return starting it again once it ended, and the shell
//! ended with its tab.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");
const harness = @import("../../ui/core/_test/harness.zig");
const rstd = @import("rstd");
const terminal_view = @import("../terminal_view.zig");
const availability = @import("../availability.zig");
const disk_changes = @import("../disk_changes.zig");
const Availability = @import("../../ui/__root__.zig").commands.Availability;
const view_tabs = @import("../view_tabs.zig");
const Process = @import("../../project/Process.zig");
const Pty = @import("../terminal/Pty.zig");
const Profiles = @import("../terminal/Profiles.zig");
const Terminals = @import("../terminal/Terminals.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;
const Fake = @import("fake_pty.zig").Fake;

/// Row `r` of the terminal's screen, trailing blanks cut, in `buf`.
fn rowText(buf: []u8, f: *Fixture, r: u16) ![]const u8 {
    const s = f.frame.terminals.list.items[0];
    var n: usize = 0;
    for (s.screen.row(r)) |c| {
        n += try std.unicode.utf8Encode(c.char, buf[n..]);
    }
    return std.mem.trimEnd(u8, buf[0..n], " ");
}

test "ide terminal view: output, keys, paste, a restart and the end with its tab" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.terminals.starter = .{ .ctx = &fake, .start = Fake.start };
    f.frame.terminals.profiles.setHost("packaged");
    _ = try view_tabs.show(&f.frame, terminal_view.name);
    try f.step();
    try f.step();
    try testing.expectEqual(@as(usize, 1), fake.starts);
    try testing.expectEqualStrings("cmd.exe", fake.command);
    try testing.expect(fake.size.columns >= 8 and fake.size.rows >= 2);

    try fake.output.appendSlice(testing.allocator, "hi \x1b[31m" ++ "there\x1b[m\r\n> ");
    try f.step();
    var buf: [4096]u8 = undefined;
    try testing.expectEqualStrings("hi there", try rowText(&buf, &f, 0));
    try testing.expectEqualStrings(">", try rowText(&buf, &f, 1));

    // the keys go to the shell
    try f.typeText("dir");
    try f.key(.@"return", 0);
    try f.key(.c, core.wm.modifier.ctrl);
    try testing.expectEqualStrings("dir\r\x03", fake.written.items);
    fake.written.clearRetainingCapacity();
    // the paste keys and Edit, Paste run the paste command
    f.h.clipboard = "a\nb";
    try f.key(.v, core.wm.modifier.ctrl);
    try testing.expectEqualStrings("a\rb", fake.written.items);
    fake.written.clearRetainingCapacity();
    try f.key(.insert, core.wm.modifier.shift);
    try testing.expectEqualStrings("a\rb", fake.written.items);
    fake.written.clearRetainingCapacity();
    try f.frame.queue.push("paste", .{});
    try f.step();
    try f.step();
    try testing.expectEqualStrings("a\rb", fake.written.items);

    // ended, then started again by Return
    fake.exit = 0;
    try f.step();
    try testing.expectEqual(@as(?u32, 0), f.frame.terminals.list.items[0].exit);
    try f.key(.@"return", 0);
    try testing.expectEqual(@as(usize, 2), fake.starts);
    try testing.expectEqual(@as(usize, 1), fake.closed);

    // closing the tab ends the shell
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    f.frame.tree.closeTab(tab);
    try f.step();
    try testing.expectEqual(@as(usize, 0), f.frame.terminals.list.items.len);
    try testing.expectEqual(@as(usize, 2), fake.closed);
}

/// The terminal's area, as the last frame laid it out.
fn area(f: *Fixture) !core.Bounds {
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    const s = f.frame.terminals.list.items[0];
    var buf: [64]u8 = undefined;
    const b = harness.findKey(root, try std.mem.print(&buf, "##terminal_{d}", .{s.tab})) orelse return error.TestUnexpectedResult;
    return b.rect;
}

test "ide terminal view: a drag selects, Ctrl+Shift+C and Ctrl+C copy, a key lets go, output keeps it on its lines" {
    var fake: Fakes = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try fake.open(&f, "hi there\r\n> ");
    const session = f.frame.terminals.list.items[0];
    const r = try area(&f);
    // across the first row, from its first cell to past its last
    try f.h.moveMouse(r.min.x + 1, r.min.y + 3);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.moveMouse(r.max.x - 1, r.min.y + 3);
    try f.step();
    try f.h.release(.left);
    try f.step();
    try testing.expect(session.selection != null);
    try f.h.push(.{ .kind = .press, .key = .c, .modifiers = core.wm.modifier.ctrl | core.wm.modifier.shift });
    try f.step();
    try testing.expectEqualStrings("hi there", f.h.state.output.clipboard_text orelse "");
    // copying lets go of it, and nothing went to the shell
    try testing.expect(session.selection == null);
    try testing.expectEqualStrings("", fake.fake.written.items);

    // Ctrl+C copies while text is selected, and is the interrupt after
    session.selection = .{ .anchor = .{ .line = 0, .column = 3 }, .head = .{ .line = 0, .column = 7 } };
    try f.h.push(.{ .kind = .press, .key = .c, .modifiers = core.wm.modifier.ctrl });
    try f.step();
    try f.step();
    try testing.expectEqualStrings("", fake.fake.written.items);
    try testing.expect(session.selection == null);
    try f.key(.c, core.wm.modifier.ctrl);
    try testing.expectEqualStrings("\x03", fake.fake.written.items);

    // output keeps a selection on its lines, until they leave the history
    session.selection = .{ .anchor = .{ .line = 0, .column = 0 }, .head = .{ .line = 0, .column = 2 } };
    try fake.fake.output.appendSlice(testing.allocator, "x\r\n");
    try f.step();
    const sel = session.selection orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 0), sel.anchor.line);
    // it goes into the history first (one burst past the whole history: #801)
    for (0..fake.fake.size.rows) |_| try fake.fake.output.appendSlice(testing.allocator, "y\r\n");
    try f.step();
    try testing.expect(session.selection != null);
    for (0..Profiles.default_scrollback) |_| try fake.fake.output.appendSlice(testing.allocator, "y\r\n");
    try f.step();
    try testing.expect(session.selection == null);
    // a key lets go of it
    session.selection = .{ .anchor = .{ .line = 0, .column = 0 }, .head = .{ .line = 0, .column = 2 } };
    try f.typeText("a");
    try testing.expect(session.selection == null);
}

test "ide terminal view: a double click selects the word under it" {
    var fake: Fakes = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try fake.open(&f, "hello world\r\n> ");
    const session = f.frame.terminals.list.items[0];
    const r = try area(&f);
    try f.h.moveMouse(r.min.x + 1, r.min.y + 3);
    try f.step();
    for (0..2) |_| {
        try f.h.press(.left);
        try f.step();
        try f.h.release(.left);
        try f.step();
    }
    try testing.expectEqual(rstd.vt.Selection.Unit.word, session.unit);
    const text = try session.selectedText(testing.allocator) orelse return error.TestUnexpectedResult;
    defer testing.allocator.free(text);
    try testing.expectEqualStrings("hello", text);
}

test "ide terminal view: scrolled up, the lines stay in view as output comes; at the bottom it follows" {
    var fake: Fakes = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    var lines: std.ArrayList(u8) = .empty;
    defer lines.deinit(testing.allocator);
    for (0..60) |i| try lines.print(testing.allocator, "{d}\r\n", .{i});
    try fake.open(&f, lines.items);
    const session = f.frame.terminals.list.items[0];
    try testing.expect(session.screen.history.count > 10);
    session.scroll = 5;
    try fake.fake.output.appendSlice(testing.allocator, "a\r\nb\r\nc\r\n");
    try f.step();
    try testing.expectEqual(@as(usize, 8), session.scroll);
    session.scroll = 0;
    try fake.fake.output.appendSlice(testing.allocator, "d\r\n");
    try f.step();
    try testing.expectEqual(@as(usize, 0), session.scroll);
}

test "ide terminal view: a blinking cursor asks for the frame where it changes" {
    var fake: Fakes = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try fake.open(&f, "> ");
    // the open files' last look, once the output rests
    f.h.now_us += disk_changes.watch_us;
    try f.step();
    try testing.expectEqual(@as(?u64, null), f.frame.redraw_in_us);
    try fake.fake.output.appendSlice(testing.allocator, "\x1b[5 q");
    try f.step();
    try f.step();
    const session = f.frame.terminals.list.items[0];
    try testing.expectEqual(rstd.vt.Screen.CursorShape.bar, session.screen.modes.cursor_shape);
    const us = f.frame.redraw_in_us orelse return error.TestUnexpectedResult;
    try testing.expect(us > 0 and us <= @as(u64, f.frame.terminals.blink_ms) * 1000);
}

/// A fake pty given to a fixture's terminals.
const Fakes = struct {
    fake: Fake = .{},

    fn deinit(self: *Fakes) void {
        self.fake.deinit();
    }

    /// Shows a Terminal tab whose shell has written `output`, on a host
    /// whose bytes are read.
    fn open(self: *Fakes, f: *Fixture, output: []const u8) !void {
        f.frame.terminals.starter = .{ .ctx = &self.fake, .start = Fake.start };
        f.frame.terminals.profiles.setHost("packaged");
        _ = try view_tabs.show(&f.frame, terminal_view.name);
        try f.step();
        try f.step();
        try self.fake.output.appendSlice(testing.allocator, output);
        try f.step();
        try f.step();
    }
};

test "ide terminal view: New Terminal opens a tab of a profile, with its name and the lines kept" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.terminals.starter = .{ .ctx = &fake, .start = Fake.start };
    const found = [_]Profiles.Profile{ .{ .name = "First", .command = "first.exe" }, .{ .name = "Second", .command = "second.exe -i" } };
    f.frame.terminals.profiles.found = &found;
    f.frame.terminals.profiles.setScrollback("50");
    // without a profile, the list of them
    try f.frame.queue.push("new_terminal", .{});
    try f.step();
    try testing.expect(f.frame.lister.open);
    try testing.expectEqualStrings(terminal_view.profiles_tag, f.frame.lister.filter_tag);
    f.frame.lister.open = false;
    try f.frame.queue.push("new_terminal", .{ .string = "Second" });
    try f.step();
    try f.step();
    try testing.expectEqualStrings("second.exe -i", fake.command);
    const s = f.frame.terminals.list.items[0];
    try testing.expectEqual(@as(usize, 50), s.screen.history.limit);
    const tab = f.frame.tree.tabFromId(s.tab) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("Second", try terminal_view.title(testing.allocator, tab, &f.frame));
    // the settings go to the user's file
    const text = try f.frame.userText(testing.allocator);
    defer testing.allocator.free(text);
    try testing.expect(std.mem.find(u8, text, "terminal_scrollback: 50") != null);
}

test "ide terminal view: a program that asks for the mouse is told of presses and the wheel, Shift selects" {
    var fake: Fakes = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try fake.open(&f, "\x1b[?1000h\x1b[?1006hhi");
    const session = f.frame.terminals.list.items[0];
    const r = try area(&f);
    try f.h.moveMouse(r.min.x + 1, r.min.y + 3);
    try f.step();
    try f.h.press(.left);
    try f.step();
    try f.h.release(.left);
    try f.step();
    try testing.expectEqualStrings("\x1b[<0;1;1M\x1b[<0;1;1m", fake.fake.written.items);
    try testing.expect(session.selection == null);
    fake.fake.written.clearRetainingCapacity();
    try f.h.push(.{ .kind = .scroll, .delta_2f32 = .{ .x = 0, .y = 120 } });
    try f.step();
    try testing.expectEqualStrings("\x1b[<65;1;1M", fake.fake.written.items);
    // off again: a press selects
    fake.fake.written.clearRetainingCapacity();
    try fake.fake.output.appendSlice(testing.allocator, "\x1b[?1000l");
    try f.step();
    try f.h.press(.left);
    try f.step();
    try testing.expectEqualStrings("", fake.fake.written.items);
    try testing.expect(session.selecting);
}

test "ide terminal view: New Agent Terminal opens the one agent's tab, which is kept as the agent's" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.terminals.starter = .{ .ctx = &fake, .start = Fake.start };
    const shells = [_]Profiles.Profile{.{ .name = "Shell", .command = "shell.exe" }};
    f.frame.terminals.profiles.found = &shells;
    try testing.expect(!agentTerminalEnabled(&f));
    const found = [_]Profiles.Profile{ shells[0], .{ .name = "Claude Code", .command = "C:\\bin\\claude.exe", .agent = .claude } };
    f.frame.terminals.profiles.found = &found;
    try testing.expect(agentTerminalEnabled(&f));
    try f.frame.queue.push("new_agent_terminal", .{});
    try f.step();
    try f.step();
    try testing.expectEqualStrings("C:\\bin\\claude.exe", fake.command);
    const s = f.frame.terminals.list.items[0];
    try testing.expectEqual(@as(?Profiles.Agent, .claude), s.agent);
    const tab = f.frame.tree.tabFromId(s.tab) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("Claude Code", try terminal_view.title(testing.allocator, tab, &f.frame));
    try f.step();
    try testing.expectEqual(s.tab, f.frame.terminals.agent_tab);
    try testing.expect(f.frame.terminals.lastAgent() == s);
    // with two agents, the list of them
    try f.frame.terminals.profiles.addProfile("opencode", "opencode.exe");
    f.frame.terminals.profiles.own.items[0].agent = .opencode;
    try f.frame.queue.push("new_agent_terminal", .{});
    try f.step();
    try testing.expect(f.frame.lister.open);
    try testing.expectEqualStrings(terminal_view.agents_tag, f.frame.lister.filter_tag);
}

fn agentTerminalEnabled(f: *Fixture) bool {
    return Availability.of(availability.of(&f.frame), "new_agent_terminal").enabled;
}

test "ide terminal view: an agent's tab is the last agent's from its start, focused or not (#485)" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.terminals.starter = .{ .ctx = &fake, .start = Fake.start };
    _ = try f.frame.terminals.open(77, .{ .columns = 10, .rows = 2 }, .{ .command = "shell.exe" });
    try testing.expectEqual(@as(u64, 0), f.frame.terminals.agent_tab);
    const s = try f.frame.terminals.open(78, .{ .columns = 10, .rows = 2 }, .{ .command = "claude.exe", .agent = .claude });
    try testing.expectEqual(@as(u64, 78), f.frame.terminals.agent_tab);
    try testing.expect(f.frame.terminals.lastAgent() == s);
}

test "ide terminal view: the default host, which writes into the screen itself" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.terminals.starter = .{ .ctx = &fake, .start = Fake.start };
    _ = try view_tabs.show(&f.frame, terminal_view.name);
    try f.step();
    try f.step();
    try testing.expectEqual(.server, fake.host);
    const s = f.frame.terminals.list.items[0];
    fake.draw("hi\r\n\x1b[6n");
    try f.step();
    var buf: [4096]u8 = undefined;
    try testing.expectEqualStrings("hi", try rowText(&buf, &f, 0));
    // the host has the answers, not the view
    try testing.expectEqualStrings("", fake.written.items);
    try f.typeText("a");
    try testing.expectEqualStrings("a", fake.written.items);
    // the lines in view stay, though the host wrote between two frames
    for (0..200) |_| fake.draw("line\r\n");
    try f.step();
    s.scroll = 5;
    const top = s.screen.history.count - s.scroll;
    fake.draw("more\r\nand more\r\n");
    try f.step();
    try testing.expectEqual(7, s.scroll);
    try testing.expectEqual(top, s.screen.history.count - s.scroll);
    // the host gives the screen its size, once
    const rows = s.screen.rows;
    try Terminals.resize(s, .{ .columns = s.screen.columns, .rows = rows - 1 });
    try testing.expectEqual(rows - 1, fake.size.rows);
    try testing.expectEqual(rows - 1, s.screen.rows);
}

test "ide terminal view: a flood of output is drawn over several frames, and the shell ends after it (#664)" {
    var fake: Fakes = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try fake.open(&f, "> ");
    const s = f.frame.terminals.list.items[0];
    const line = "a line of a flood\r\n";
    const all = 2 * Terminals.frame_output + 100;
    while (fake.fake.output.items.len < all) try fake.fake.output.appendSlice(testing.allocator, line);
    try fake.fake.output.appendSlice(testing.allocator, "the end");
    fake.fake.exit = 0;
    for (0..2) |_| {
        try f.step();
        try testing.expect(f.frame.terminals.behind and f.h.state.animating());
        try testing.expect(s.running());
    }
    try f.step();
    try testing.expect(!f.frame.terminals.behind);
    try testing.expectEqual(0, s.exit);
    var buf: [4096]u8 = undefined;
    try testing.expectEqualStrings("the end", try rowText(&buf, &f, s.screen.rows - 1));
}
