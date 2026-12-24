//! Tests: Send Reference to Agent types the focused file's reference into
//! the agent tab last focused, as a paste, and focuses that tab; grayed
//! without an agent tab or a text tab.

const std = @import("std");
const frame_test = @import("frame.zig");
const availability = @import("../availability.zig");
const terminal_view = @import("../terminal_view.zig");
const Availability = @import("../../ui/__root__.zig").commands.Availability;
const Fake = @import("fake_pty.zig").Fake;
const Profiles = @import("../terminal/Profiles.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

fn enabled(f: *Fixture) bool {
    return Availability.of(availability.of(&f.frame), "send_reference_to_agent").enabled;
}

test "ide agent reference: the file and its selected lines typed into the agent's tab" {
    var fake: Fake = .{};
    defer fake.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.terminals.starter = .{ .ctx = &fake, .start = Fake.start };
    f.frame.terminals.profiles.setHost("packaged");
    const found = [_]Profiles.Profile{.{ .name = "Fake Claude", .command = "fake.exe", .agent = .claude }};
    f.frame.terminals.profiles.found = &found;
    try f.openSamples();
    try f.step();
    try testing.expect(!enabled(&f));
    const text_tab = f.frame.tree.focused.tabs.items[0];

    try f.frame.queue.push("new_agent_terminal", .{});
    try f.step();
    try f.step();
    try f.step();
    const s = f.frame.terminals.lastAgent() orelse return error.TestUnexpectedResult;
    // back to the text tab, its first line selected to the second's start
    f.frame.tree.focusTab(text_tab.panel, text_tab);
    f.frame.tree.focusPanel(text_tab.panel);
    try f.step();
    try testing.expect(enabled(&f));
    const doc = f.frame.documents.find(text_tab.expr) orelse return error.TestUnexpectedResult;
    try doc.buf.setSelections(&.{.{ .cursor = 0, .mark = doc.buf.len() }}, 0);
    try f.frame.queue.push("send_reference_to_agent", .{ .tab = text_tab.id });
    try f.step();
    try testing.expectEqualStrings("@hello.zig#L1 ", fake.written.items);
    // the agent's tab has the focus
    const sel = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqual(s.tab, sel.id);

    // bracketed where the program asked, no lines without a selection
    fake.written.clearRetainingCapacity();
    try fake.output.appendSlice(testing.allocator, "\x1b[?2004h");
    try f.step();
    try doc.buf.setSelections(&.{.at(3)}, 0);
    try f.frame.queue.push("send_reference_to_agent", .{ .tab = text_tab.id });
    try f.step();
    try testing.expectEqualStrings("\x1b[200~@hello.zig \x1b[201~", fake.written.items);
    _ = terminal_view;
}
