//! Tests: closing the window while the debugger has a live process asks
//! first, and goes on only once confirmed (#611).

const std = @import("std");
const exit_question = @import("../exit_question.zig");
const frame_test = @import("frame.zig");
const harness = @import("../../ui/core/_test/harness.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

fn has(f: *Fixture, string: []const u8) bool {
    const root = f.h.state.rootBox() orelse return false;
    return harness.findString(root, string) != null;
}

test "ide exit question: nothing debugged, nothing asked" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try testing.expect(exit_question.mayClose(&f.frame));
    try f.step();
    try testing.expect(!f.frame.exit_requested and !has(&f, "Are you sure you want to exit?"));
}

test "ide exit question: a live process is asked about each time, and only Yes closes" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 1000, .y = 600 };
    try f.frame.debugger.apply(&.{.{ .kind = .new_proc }});
    try testing.expect(!exit_question.mayClose(&f.frame));
    try f.step();
    try f.step();
    try testing.expect(has(&f, "Are you sure you want to exit?"));
    try testing.expect(has(&f, "The debugger is still attached to a live process."));
    // the close button again, the question still asked, is no answer
    try testing.expect(!exit_question.mayClose(&f.frame));
    try f.popupKey(.esc);
    try testing.expect(f.frame.exit_question.asked == null and !f.frame.exit_requested);

    try f.frame.debugger.apply(&.{.{ .kind = .new_proc }});
    try testing.expect(!exit_question.mayClose(&f.frame));
    try f.step();
    try f.step();
    try testing.expect(has(&f, "The debugger is still attached to live processes."));
    try f.click(.left, "Yes###popup_yes");
    try testing.expect(f.frame.exit_requested);
    // once: a closing stopped after it, for files not saved, asks again
    try testing.expect(exit_question.mayClose(&f.frame));
    try testing.expect(!exit_question.mayClose(&f.frame));
}
