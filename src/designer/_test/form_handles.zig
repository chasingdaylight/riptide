const std = @import("std");

const Session = @import("../Session.zig");
const form_handles = @import("../form_handles.zig");
const Tied = @import("tied.zig").Tied;

const testing = std.testing;

test "the form's handles lie just outside its right and bottom edges" {
    try testing.expectEqual(.se, form_handles.at(340, 150, 342, 152));
    try testing.expectEqual(.e, form_handles.at(340, 150, 340, 74));
    try testing.expectEqual(.s, form_handles.at(340, 150, 168, 156));
    // inside the client area there is none
    try testing.expectEqual(null, form_handles.at(340, 150, 338, 148));
    try testing.expectEqual(null, form_handles.at(340, 150, 342, 20));
}

test "dragging a handle sizes the form on the grid, the edge alone or both" {
    const start: form_handles.Size = .{ .width = 340, .height = 150 };
    try testing.expectEqual(form_handles.Size{ .width = 372, .height = 150 }, form_handles.drag(start, .e, 31, 40));
    try testing.expectEqual(form_handles.Size{ .width = 340, .height = 120 }, form_handles.drag(start, .s, 9, -29));
    try testing.expectEqual(form_handles.Size{ .width = 320, .height = 160 }, form_handles.drag(start, .se, -21, 11));
    try testing.expectEqual(form_handles.Size{ .width = 8, .height = 8 }, form_handles.drag(start, .se, -999, -999));
}

test "a drag of the form's handle is one step" {
    var tied: Tied = undefined;
    try tied.init(testing.allocator, .zig, &.{ .width = 340, .height = 150 });
    defer tied.deinit();
    const session = &tied.session;
    try session.begin();
    for ([_]i32{ 4, 12, 31 }) |dx| {
        const size = form_handles.drag(.{ .width = 340, .height = 150 }, .se, dx, dx);
        try session.resizeForm(size.width, size.height);
    }
    try session.end();
    try testing.expectEqual(372, session.form.width);
    try testing.expectEqual(180, session.form.height);
    try testing.expect(try session.undo());
    try testing.expectEqual(340, session.form.width);
    try testing.expectEqual(150, session.form.height);
    try testing.expect(!session.canUndo());
}
