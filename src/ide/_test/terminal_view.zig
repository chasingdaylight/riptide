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
const Availability = @import("../../ui/__root__.zig").commands.Availability;
const view_tabs = @import("../view_tabs.zig");
const Process = @import("../../project/Process.zig");
const Pty = @import("../terminal/Pty.zig");
const Profiles = @import("../terminal/Profiles.zig");
const Terminals = @import("../terminal/Terminals.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;

const Fake = struct {
    starts: usize = 0,
    command: []const u8 = "",
    cwd: []const u8 = "",
    env: []const Pty.Var = &.{},
    size: Pty.Size = .{ .columns = 0, .rows = 0 },
    output: std.ArrayList(u8) = .empty,
    written: std.ArrayList(u8) = .empty,
    exit: ?u32 = null,
    closed: usize = 0,

    fn deinit(self: *Fake) void {
        self.output.deinit(testing.allocator);
        self.written.deinit(testing.allocator);
    }

    fn start(ctx: ?*anyopaque, gpa: Allocator, command_line: []const u8, cwd: []const u8, env: []const Pty.Var, size: Pty.Size, wake: ?Process.Wake) Pty.StartError!Pty {
        _ = gpa;
        _ = wake;
        const self: *Fake = @ptrCast(@alignCast(ctx orelse return error.CannotStart));
        self.starts += 1;
        self.command = command_line;
        self.cwd = cwd;
        self.env = env;
        self.size = size;
        self.exit = null;
        return .{ .ctx = self, .vtable = &vtable };
    }

    const vtable: Pty.VTable = .{ .take = take, .write = write, .resize = resize, .exitCode = exitCode, .close = close };

    fn of(ctx: *anyopaque) *Fake {
        return @ptrCast(@alignCast(ctx));
    }

    fn take(ctx: *anyopaque, gpa: Allocator, out: *std.ArrayList(u8)) Allocator.Error!void {
        const self = of(ctx);
        try out.appendSlice(gpa, self.output.items);
        self.output.clearRetainingCapacity();
    }

    fn write(ctx: *anyopaque, bytes: []const u8) Allocator.Error!void {
        try of(ctx).written.appendSlice(testing.allocator, bytes);
    }

    fn resize(ctx: *anyopaque, size: Pty.Size) void {
        of(ctx).size = size;
    }

    fn exitCode(ctx: *anyopaque) ?u32 {
        return of(ctx).exit;
    }

    fn close(ctx: *anyopaque) void {
        of(ctx).closed += 1;
    }
};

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

    /// Shows a Terminal tab whose shell has written `output`.
    fn open(self: *Fakes, f: *Fixture, output: []const u8) !void {
        f.frame.terminals.starter = .{ .ctx = &self.fake, .start = Fake.start };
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
