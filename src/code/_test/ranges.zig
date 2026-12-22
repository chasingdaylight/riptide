const std = @import("std");

const Form = @import("../../form/Form.zig");
const Source = @import("../Source.zig");
const files = @import("../files.zig");
const read = @import("../read.zig");

const testing = std.testing;

const common = @import("common.zig");
const example = common.example;

fn readC(a: std.mem.Allocator, fields: []const u8, diagnostic: *read.Diagnostic) !Source {
    const body = try std.mem.concat(a, u8, &.{ "static const RiptideControl f_controls[F_COUNT] = {\n    [F_A] = { .kind = RIPTIDE_SLIDER, .width = 8, .height = 8", fields, " },\n};\nconst RiptideFormDesc f_form = { .controls = f_controls, .count = F_COUNT };\n" });
    return read.read(a, .c, .{ body, "enum { F_A, F_COUNT };\nextern const RiptideFormDesc f_form;\n" }, diagnostic);
}

fn readZig(a: std.mem.Allocator, row: []const u8, diagnostic: *read.Diagnostic) !Source {
    const text = try std.mem.concat(a, u8, &.{ "pub const Control = enum { a };\npub const form: riptide_form.Form = .{ .controls = &.{\n", row, "\n} };" });
    return read.read(a, .zig, .{ text, "" }, diagnostic);
}

test "a range and value read in both languages; C's missing maximum is 100 only with a minimum of 0" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diagnostic: read.Diagnostic = .{};
    const zig = try readZig(a, ".{ .kind = .slider, .width = 8, .height = 8, .minimum = -10, .value = 5 },", &diagnostic);
    try testing.expectEqual(-10, zig.form.controls[0].minimum);
    try testing.expectEqual(100, zig.form.controls[0].maximum);
    try testing.expectEqual(5, zig.form.controls[0].value);
    const plain = try readC(a, "", &diagnostic);
    try testing.expectEqual(100, plain.form.controls[0].maximum);
    const low = try readC(a, ", .minimum = -10", &diagnostic);
    try testing.expectEqual(0, low.form.controls[0].maximum);
    const given = try readC(a, ", .minimum = -10, .maximum = 50, .value = 20", &diagnostic);
    try testing.expectEqual(50, given.form.controls[0].maximum);
    try testing.expectEqual(20, given.form.controls[0].value);
}

test "ranges that are not right do not read" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cases = [_]struct { row: []const u8, says: []const u8 }{
        .{ .row = ".{ .kind = .label, .width = 8, .height = 8, .value = 1 },", .says = "holds no value in a range" },
        .{ .row = ".{ .kind = .slider, .width = 8, .height = 8, .maximum = 0 },", .says = "needs a maximum above its minimum" },
        .{ .row = ".{ .kind = .progressbar, .width = 8, .height = 8, .value = 101 },", .says = "its value between them" },
        .{ .row = ".{ .kind = .progressbar, .width = 8, .height = 8, .minimum = 5 },", .says = "its value between them" },
    };
    for (cases) |case| {
        var diagnostic: read.Diagnostic = .{};
        try testing.expectError(error.Unreadable, readZig(a, case.row, &diagnostic));
        if (std.mem.find(u8, diagnostic.message, case.says) == null) {
            std.debug.print("said: {s}\n", .{diagnostic.message});
            return error.TestUnexpectedDiagnostic;
        }
    }
    var diagnostic: read.Diagnostic = .{};
    try testing.expectError(error.Unreadable, readC(a, ", .minimum = 5, .value = 6", &diagnostic));
}

test "a range and value written: set, changed and taken out" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "hello/hello.form.zig", "hello/hello.form.c" }) |path| {
        const zig = std.mem.endsWith(u8, path, ".zig");
        const source = try example(a, path);
        var form = source.form;
        const controls = try a.dupe(Form.Control, source.form.controls);
        controls[2].kind = .slider;
        controls[2].flags = .empty;
        controls[2].handlers = .initFill("");
        controls[2].minimum = -10;
        controls[2].value = 30;
        form.controls = controls;
        const back = try files.update(a, &source, &form);
        try testing.expect(back.form.same(&form));
        // C writes the maximum of 100, which it would read as 0 with this minimum
        const want = if (zig) ".minimum = -10, .value = 30" else ".minimum = -10, .maximum = 100, .value = 30";
        if (std.mem.find(u8, back.texts[0], want) == null) {
            std.debug.print("wrote: {s}\n", .{back.texts[0]});
            return error.TestNotWritten;
        }
        // back to the range of 0 to 100
        var plain = back.form;
        const kept = try a.dupe(Form.Control, back.form.controls);
        kept[2].minimum = 0;
        kept[2].value = 0;
        plain.controls = kept;
        const again = try files.update(a, &back, &plain);
        try testing.expect(again.form.same(&plain));
        for ([_][]const u8{ ".minimum", ".maximum", ".value" }) |field| try testing.expect(std.mem.find(u8, again.texts[0], field) == null);
    }
}
