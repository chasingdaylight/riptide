//! Tests: where the window opens, on the displays that are there.

const std = @import("std");
const window_place = @import("../window_place.zig");

const testing = std.testing;
const Rect = window_place.Rect;
const Display = window_place.Display;
const fit = window_place.fit;

fn rect(left: i32, top: i32, width: i32, height: i32) Rect {
    return .{ .left = left, .top = top, .right = left + width, .bottom = top + height };
}

const main: Display = .{ .room = rect(0, 0, 1920, 1040) };
const second: Display = .{ .room = rect(1920, 0, 2560, 1400) };
const left_one: Display = .{ .room = rect(-1920, -200, 1920, 1040) };

test "window place: read as it was written" {
    const gpa = testing.allocator;
    const p: window_place.Place = .{ .rect = rect(-1900, -100, 1300, 900), .maximized = true, .dpi = 144 };
    const text = try window_place.write(gpa, p);
    defer gpa.free(text);
    try testing.expectEqual(p, try window_place.read(gpa, text));
    const none = try window_place.write(gpa, null);
    defer gpa.free(none);
    try testing.expectEqualStrings("", none);
    for ([_][]const u8{
        "",
        "window_place: {}\n",
        "window_place: 1\n",
        "window_place: { left: \"0\", top: \"0\", width: \"0\", height: \"10\" }\n",
        "window_place: { left: \"0\", top: \"0\", width: \"-5\", height: \"10\" }\n",
        "window_place: { left: \"99999999\", top: \"0\", width: \"500\", height: \"400\" }\n",
        "window_place: { left: \"here\", top: \"0\", width: \"500\", height: \"400\" }\n",
        "window_place: { left: \"0\", top: \"0\", width: \"500\", height: \"400\", dpi: \"0\" }\n",
    }) |bad| try testing.expectEqual(null, try window_place.read(gpa, bad));
}

test "window place: it stays where it was, while it can be reached" {
    const both = [_]Display{ main, second, left_one };
    for ([_]Rect{
        rect(100, 100, 1280, 800),
        rect(2000, 50, 1280, 800),
        rect(-1800, -150, 1280, 800),
        // over two displays, and larger than one
        rect(1000, 100, 1800, 900),
        // beside the edges of the screen, as Windows places it
        rect(-7, 0, 974, 1047),
        // mostly below, its title still there
        rect(300, 900, 1280, 800),
    }) |r| try testing.expectEqual(r, fit(.{ .rect = r }, &both));
}

test "window place: on a display that is gone, or smaller now" {
    const one = [_]Display{main};
    try testing.expectEqual(null, fit(.{ .rect = rect(0, 0, 10, 10) }, &.{}));
    // from the right, the left and above
    try testing.expectEqual(rect(640, 50, 1280, 800), fit(.{ .rect = rect(2000, 50, 1280, 800) }, &one));
    try testing.expectEqual(rect(0, 0, 1280, 800), fit(.{ .rect = rect(-1800, -150, 1280, 800) }, &one));
    try testing.expectEqual(rect(100, 0, 1280, 800), fit(.{ .rect = rect(100, -500, 1280, 800) }, &one));
    // too large for the one left
    try testing.expectEqual(rect(0, 0, 1920, 1040), fit(.{ .rect = rect(1930, 10, 2500, 1300) }, &one));
    try testing.expectEqual(rect(0, 0, 1920, 1040), fit(.{ .rect = rect(0, 0, 2500, 1300) }, &one));
    // a corner alone is no way to take hold of it
    try testing.expectEqual(rect(640, 240, 1280, 800), fit(.{ .rect = rect(1880, 1030, 1280, 800) }, &one));
}

test "window place: at another DPI it is as large to the eye" {
    const fine = [_]Display{.{ .room = rect(0, 0, 3840, 2080), .dpi = 192 }};
    try testing.expectEqual(rect(100, 100, 2560, 1600), fit(.{ .rect = rect(100, 100, 1280, 800) }, &fine));
    const coarse = [_]Display{main};
    try testing.expectEqual(rect(200, 100, 1280, 800), fit(.{ .rect = rect(200, 100, 2560, 1600), .dpi = 192 }, &coarse));
    // the display with another DPI is gone, and the one left has none of it
    try testing.expectEqual(rect(640, 100, 1280, 800), fit(.{ .rect = rect(4000, 100, 2560, 1600), .dpi = 192 }, &coarse));
}
