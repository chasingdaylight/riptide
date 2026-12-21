const std = @import("std");

const Form = @import("../../form/Form.zig");
const clip = @import("../clip.zig");

const testing = std.testing;

const picked = [_]Form.Control{
    .{ .id = 7, .kind = .label, .name = "prompt", .text = "Your \"name\":", .x = 16, .y = 20, .width = 80, .height = 20 },
    .{ .id = 3, .kind = .button, .name = "close", .text = "Close", .x = 236, .y = 110, .width = 88, .height = 26, .handlers = .init(.{ .click = "close", .change = "", .select = "" }) },
};

fn expectSame(want: []const Form.Control, got: []const Form.Control) !void {
    try testing.expectEqual(want.len, got.len);
    for (want, got) |*a, *b| try testing.expect(Form.sameControl(a, b));
}

test "controls go to the clipboard as a Zig form's file and come back" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const text = try clip.write(arena.allocator(), .zig, &picked);
    try testing.expect(std.mem.find(u8, text, "pub const Control = enum {\n    prompt,\n    close,\n};") != null);
    try testing.expect(std.mem.find(u8, text, ".click = handlers.close") != null);
    try expectSame(&picked, try clip.parse(arena.allocator(), text));
}

test "a C form's controls are its header and source in one text" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var named = picked;
    named[0].name = "HELLO_PROMPT";
    named[1].name = "HELLO_CLOSE";
    const text = try clip.write(arena.allocator(), .c, &named);
    const header = std.mem.find(u8, text, "CLIPBOARD_COUNT") orelse return error.TestExpectedFound;
    const table = std.mem.find(u8, text, "[HELLO_CLOSE] = {") orelse return error.TestExpectedFound;
    try testing.expect(header < table);
    try testing.expect(std.mem.find(u8, text, "void close(RiptideForm *form);") != null);
    try expectSame(&named, try clip.parse(arena.allocator(), text));
}

test "text that holds no form is not pasted" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    try testing.expectError(error.NotAForm, clip.parse(arena.allocator(), "hello world"));
    try testing.expectError(error.NotAForm, clip.parse(arena.allocator(), ""));
    try testing.expectError(error.NotAForm, clip.parse(arena.allocator(), "pub const Control = enum { a };"));
}
