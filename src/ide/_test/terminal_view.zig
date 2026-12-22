//! Tests: the Terminal view on a pty of the test's own, which starts no
//! program: the shell's output on the screen, the keys and pasted text
//! written to it, Return starting it again once it ended, and the shell
//! ended with its tab.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const frame_test = @import("frame.zig");
const terminal_view = @import("../terminal_view.zig");
const view_tabs = @import("../view_tabs.zig");
const Process = @import("../../project/Process.zig");
const Pty = @import("../terminal/Pty.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;
const Fixture = frame_test.Fixture;

const Fake = struct {
    starts: usize = 0,
    command: []const u8 = "",
    cwd: []const u8 = "",
    size: Pty.Size = .{ .columns = 0, .rows = 0 },
    output: std.ArrayList(u8) = .empty,
    written: std.ArrayList(u8) = .empty,
    exit: ?u32 = null,
    closed: usize = 0,

    fn deinit(self: *Fake) void {
        self.output.deinit(testing.allocator);
        self.written.deinit(testing.allocator);
    }

    fn start(ctx: ?*anyopaque, gpa: Allocator, command_line: []const u8, cwd: []const u8, size: Pty.Size, wake: ?Process.Wake) Pty.StartError!Pty {
        _ = gpa;
        _ = wake;
        const self: *Fake = @ptrCast(@alignCast(ctx orelse return error.CannotStart));
        self.starts += 1;
        self.command = command_line;
        self.cwd = cwd;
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

    fn write(ctx: *anyopaque, bytes: []const u8) void {
        of(ctx).written.appendSlice(testing.allocator, bytes) catch {};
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
    try f.h.push(.{ .kind = .edit, .flags = core.event_flag.paste, .string = "a\nb" });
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
