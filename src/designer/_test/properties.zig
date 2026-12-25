//! Tests: the properties shown for a control and for the form, their
//! values, and setting them, each one step, with words for bad values.

const std = @import("std");

const Session = @import("../Session.zig");
const properties = @import("../properties.zig");
const Tied = @import("tied.zig").Tied;

const testing = std.testing;

test "properties: the form's fields, set and undone one at a time" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tied: Tied = undefined;
    try tied.init(testing.allocator, .zig, &.{ .title = "Old" });
    defer tied.deinit();
    const session = &tied.session;

    try testing.expectEqualStrings("Form", try properties.heading(a, session));
    try testing.expect(properties.shown(session, .text) and properties.shown(session, .min_width) and properties.shown(session, .load));
    try testing.expect(!properties.shown(session, .name) and !properties.shown(session, .x) and !properties.shown(session, .click));
    try testing.expect(properties.alignment(session) == null);
    try testing.expect(!properties.hasFlag(session, .disabled));

    try testing.expectEqual(null, try properties.set(a, session, .text, "New"));
    try testing.expectEqual(null, try properties.set(a, session, .width, " 300 "));
    try testing.expectEqualStrings("New", try properties.value(a, session, .text));
    try testing.expectEqualStrings("300", try properties.value(a, session, .width));
    try testing.expectEqualStrings("\"wide\" is no whole number.", (try properties.set(a, session, .height, "wide")) orelse "");
    try testing.expect(std.mem.startsWith(u8, (try properties.set(a, session, .load, "9go")) orelse "", "\"9go\" cannot name a function"));
    try testing.expectEqual(null, try properties.set(a, session, .load, "onLoad"));
    try testing.expectEqualStrings("onLoad", try properties.value(a, session, .load));

    // each field set is one step
    try testing.expect(try session.undo());
    try testing.expectEqualStrings("", try properties.value(a, session, .load));
    try testing.expect(try session.undo());
    try testing.expectEqualStrings("New", try properties.value(a, session, .text));
    try testing.expectEqualStrings("480", try properties.value(a, session, .width));
}

test "properties: a control's fields, flags and alignment" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var session: Session = try .init(testing.allocator, &.{});
    defer session.deinit();
    _ = try session.add(.label, 10, 10);
    _ = try session.add(.button, 10, 60);

    try testing.expectEqualStrings("button1 (Button)", try properties.heading(a, &session));
    try testing.expect(properties.shown(&session, .click) and !properties.shown(&session, .change) and !properties.shown(&session, .load));
    try testing.expect(properties.hasFlag(&session, .default_button) and !properties.hasFlag(&session, .sorted));
    try testing.expect(properties.alignment(&session) == null);

    try testing.expectEqualStrings("Another control is named \"label1\".", (try properties.set(a, &session, .name, "label1")) orelse "");
    try testing.expectEqual(null, try properties.set(a, &session, .name, "ok"));
    try testing.expectEqual(null, try properties.set(a, &session, .x, "40"));
    try testing.expectEqual(null, try properties.set(a, &session, .click, "onOk"));
    try testing.expectEqualStrings("ok", try properties.value(a, &session, .name));
    try testing.expectEqualStrings("40", try properties.value(a, &session, .x));
    try testing.expectEqualStrings("onOk", try properties.value(a, &session, .click));

    try properties.setFlag(&session, .disabled, true);
    try testing.expect(properties.flagOn(&session, .disabled));
    // a flag the kind has not is left as it is
    try properties.setFlag(&session, .sorted, true);
    try testing.expect(!properties.flagOn(&session, .sorted));

    _ = try session.click(0, false);
    try testing.expectEqual(.left, properties.alignment(&session) orelse return error.TestUnexpectedResult);
    try properties.setAlignment(&session, .right);
    try testing.expectEqual(.right, properties.alignment(&session) orelse return error.TestUnexpectedResult);
}

test "properties: a progress bar's and slider's range and value" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tied: Tied = undefined;
    try tied.init(testing.allocator, .zig, &.{});
    defer tied.deinit();
    const session = &tied.session;
    const label = try session.add(.label, 0, 0);
    try testing.expect(!properties.shown(session, .minimum) and !properties.shown(session, .value));
    try testing.expectEqual(null, try properties.set(a, session, .value, "5"));
    try testing.expectEqual(0, session.controls.items[label].value);

    const slider = try session.add(.slider, 0, 40);
    try testing.expect(properties.shown(session, .minimum) and properties.shown(session, .maximum) and properties.shown(session, .value));
    try testing.expectEqualStrings("100", try properties.value(a, session, .maximum));
    try testing.expectEqual(null, try properties.set(a, session, .minimum, "-10"));
    try testing.expectEqual(null, try properties.set(a, session, .value, "30"));
    const bad = "The maximum must be above the minimum, and the value between them.";
    try testing.expectEqualStrings(bad, (try properties.set(a, session, .maximum, "20")) orelse "");
    try testing.expectEqualStrings(bad, (try properties.set(a, session, .minimum, "200")) orelse "");
    const s = &session.controls.items[slider];
    try testing.expect(s.minimum == -10 and s.maximum == 100 and s.value == 30);
    try testing.expect(try session.undo());
    try testing.expectEqual(0, session.controls.items[slider].value);
}
