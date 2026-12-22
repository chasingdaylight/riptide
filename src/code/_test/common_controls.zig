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

test "a date picker, a list view and a tree view, written and read in both languages" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "hello/hello.form.zig", "hello/hello.form.c" }) |path| {
        const zig = std.mem.endsWith(u8, path, ".zig");
        const source = try example(a, path);
        var form = source.form;
        const date: Form.Control = .{ .id = 90, .kind = .datepicker, .name = if (zig) "date" else "HELLO_DATE", .width = 160, .height = 23, .handlers = .initDefault("", .{ .change = if (zig) "greet" else "hello_greet" }) };
        const list: Form.Control = .{ .id = 91, .kind = .listview, .name = if (zig) "list" else "HELLO_LIST", .width = 240, .height = 120, .handlers = .initDefault("", .{ .select = if (zig) "greet" else "hello_greet", .double_click = if (zig) "close" else "hello_close" }) };
        const tree: Form.Control = .{ .id = 92, .kind = .treeview, .name = if (zig) "tree" else "HELLO_TREE", .width = 160, .height = 160 };
        form.controls = try std.mem.concat(a, Form.Control, &.{ try controls(a, &source), &.{ date, list, tree } });
        if (form.tab_order) |ids| form.tab_order = try std.mem.concat(a, u32, &.{ ids, &.{ 90, 91, 92 } });
        try testing.expectEqual(null, form.problem());
        const texts = try write.write(a, &source, &form);
        const rows: [3][]const u8 = if (zig) .{
            ".{ .kind = .datepicker, .x = 0, .y = 0, .width = 160, .height = 23, .change = handlers.greet }",
            ".{ .kind = .listview, .x = 0, .y = 0, .width = 240, .height = 120, .select = handlers.greet, .double_click = handlers.close }",
            ".{ .kind = .treeview, .x = 0, .y = 0, .width = 160, .height = 160 }",
        } else .{
            "[HELLO_DATE] = { .kind = RIPTIDE_DATEPICKER, .x = 0, .y = 0, .width = 160, .height = 23, .change = hello_greet }",
            "[HELLO_LIST] = { .kind = RIPTIDE_LISTVIEW, .x = 0, .y = 0, .width = 240, .height = 120, .select = hello_greet, .double_click = hello_close }",
            "[HELLO_TREE] = { .kind = RIPTIDE_TREEVIEW, .x = 0, .y = 0, .width = 160, .height = 160 }",
        };
        for (rows) |row| try testing.expect(std.mem.find(u8, texts[0], row) != null);
        const back = try files.update(a, &source, &form);
        try testing.expectEqual(.treeview, back.form.controls[7].kind);
    }
}

test "a status bar, written and read in both languages" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "hello/hello.form.zig", "hello/hello.form.c" }) |path| {
        const zig = std.mem.endsWith(u8, path, ".zig");
        const source = try example(a, path);
        var form = source.form;
        const status: Form.Control = .{ .id = 90, .kind = .statusbar, .name = if (zig) "status" else "HELLO_STATUS", .text = "Ready", .y = 128, .width = 340, .height = 22 };
        form.controls = try std.mem.concat(a, Form.Control, &.{ try controls(a, &source), &.{status} });
        if (form.tab_order) |ids| form.tab_order = try std.mem.concat(a, u32, &.{ ids, &.{90} });
        try testing.expectEqual(null, form.problem());
        const texts = try write.write(a, &source, &form);
        const row = if (zig)
            ".{ .kind = .statusbar, .text = \"Ready\", .x = 0, .y = 128, .width = 340, .height = 22 }"
        else
            "[HELLO_STATUS] = { .kind = RIPTIDE_STATUSBAR, .text = L\"Ready\", .x = 0, .y = 128, .width = 340, .height = 22 }";
        try testing.expect(std.mem.find(u8, texts[0], row) != null);
        const back = try files.update(a, &source, &form);
        try testing.expectEqual(.statusbar, back.form.controls[5].kind);
    }
}
