const std = @import("std");

const Form = @import("../../form/Form.zig");
const files = @import("../files.zig");
const write = @import("../write.zig");

const testing = std.testing;

const common = @import("common.zig");
const example = common.example;
const controls = common.controls;

test "a progress bar and a slider, written and read in both languages" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "hello/hello.form.zig", "hello/hello.form.c" }) |path| {
        const zig = std.mem.endsWith(u8, path, ".zig");
        const source = try example(a, path);
        var form = source.form;
        const progress: Form.Control = .{ .id = 90, .kind = .progressbar, .name = if (zig) "progress" else "HELLO_PROGRESS", .x = 16, .y = 150, .width = 160, .height = 20 };
        const volume: Form.Control = .{ .id = 91, .kind = .slider, .name = if (zig) "volume" else "HELLO_VOLUME", .x = 16, .y = 180, .width = 160, .height = 30, .handlers = .initDefault("", .{ .change = if (zig) "greet" else "hello_greet" }) };
        form.controls = try std.mem.concat(a, Form.Control, &.{ try controls(a, &source), &.{ progress, volume } });
        if (form.tab_order) |ids| form.tab_order = try std.mem.concat(a, u32, &.{ ids, &.{ 90, 91 } });
        try testing.expectEqual(null, form.problem());
        const texts = try write.write(a, &source, &form);
        const rows: [2][]const u8 = if (zig) .{
            ".{ .kind = .progressbar, .x = 16, .y = 150, .width = 160, .height = 20 }",
            ".{ .kind = .slider, .x = 16, .y = 180, .width = 160, .height = 30, .change = handlers.greet }",
        } else .{
            "[HELLO_PROGRESS] = { .kind = RIPTIDE_PROGRESSBAR, .x = 16, .y = 150, .width = 160, .height = 20 }",
            "[HELLO_VOLUME] = { .kind = RIPTIDE_SLIDER, .x = 16, .y = 180, .width = 160, .height = 30, .change = hello_greet }",
        };
        for (rows) |row| try testing.expect(std.mem.find(u8, texts[0], row) != null);
        const back = try files.update(a, &source, &form);
        try testing.expectEqual(.slider, back.form.controls[6].kind);
    }
}

test "a progress bar has no event; a slider only its change" {
    var bar: Form = .{ .controls = &.{.{ .kind = .progressbar, .name = "bar", .width = 8, .height = 8, .handlers = .initDefault("", .{ .change = "moved" }) }} };
    const found = bar.problem() orelse return error.TestExpectedProblem;
    try testing.expectEqual(.change, found.no_such_event.event);
    bar.controls = &.{.{ .kind = .slider, .name = "volume", .width = 8, .height = 8, .handlers = .initDefault("", .{ .change = "moved" }) }};
    try testing.expectEqual(null, bar.problem());
}
