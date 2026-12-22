const std = @import("std");

const Form = @import("../../form/Form.zig");
const kinds = @import("../../form/kinds.zig");
const files = @import("../files.zig");
const read = @import("../read.zig");
const write = @import("../write.zig");

const testing = std.testing;

const common = @import("common.zig");
const example = common.example;
const replace = common.replace;

test "anchors and docks read in both languages" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diagnostic: read.Diagnostic = .{};
    const zig = try read.read(a, .zig, .{
        \\pub const Control = enum { a, b, c };
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{ .kind = .button, .width = 8, .height = 8, .anchor = .{ .right = true, .bottom = true } },
        \\    .{ .kind = .listbox, .width = 8, .height = 8, .dock = .fill },
        \\    .{ .kind = .label, .width = 8, .height = 8, .anchor = .{ .left = true, .none = true }, .dock = .none },
        \\} };
        ,
        "",
    }, &diagnostic);
    try testing.expectEqual(@as(kinds.Anchor, .{ .right = true, .bottom = true }), zig.form.controls[0].anchor);
    try testing.expectEqual(.fill, zig.form.controls[1].dock);
    try testing.expectEqual(@as(kinds.Anchor, .{ .left = true, .none = true }), zig.form.controls[2].anchor);
    const c = try read.read(a, .c, .{
        \\static const RiptideControl f_controls[F_COUNT] = {
        \\    [F_A] = { .kind = RIPTIDE_BUTTON, .width = 8, .height = 8, .anchor = RIPTIDE_ANCHOR_LEFT | RIPTIDE_ANCHOR_RIGHT | RIPTIDE_ANCHOR_NONE },
        \\    [F_B] = { .kind = RIPTIDE_LISTBOX, .width = 8, .height = 8, .dock = RIPTIDE_DOCK_TOP },
        \\    [F_C] = { .kind = RIPTIDE_LABEL, .width = 8, .height = 8, .anchor = 0 },
        \\};
        \\const RiptideFormDesc f_form = { .controls = f_controls, .count = F_COUNT };
        ,
        \\enum { F_A, F_B, F_C, F_COUNT };
        \\extern const RiptideFormDesc f_form;
    }, &diagnostic);
    try testing.expectEqual(@as(kinds.Anchor, .{ .left = true, .right = true, .none = true }), c.form.controls[0].anchor);
    try testing.expectEqual(.top, c.form.controls[1].dock);
    try testing.expect(c.form.controls[2].anchor.isDefault());
}

test "an anchor or dock that is not one does not read" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const zig_cases = [_]struct { row: []const u8, says: []const u8 }{
        .{ .row = ".{ .kind = .label, .width = 8, .height = 8, .anchor = .{ .middle = true } },", .says = "an anchor has no field \"middle\"" },
        .{ .row = ".{ .kind = .label, .width = 8, .height = 8, .anchor = .{ .kind = .label } },", .says = "an anchor has no field \"kind\"" },
        .{ .row = ".{ .kind = .label, .width = 8, .height = 8, .anchor = .right },", .says = "an anchor is a struct literal" },
        .{ .row = ".{ .kind = .label, .width = 8, .height = 8, .dock = .center },", .says = "a dock is none, top" },
        .{ .row = ".{ .kind = .statusbar, .width = 8, .height = 8, .dock = .bottom },", .says = "places itself" },
        .{ .row = ".{ .kind = .label, .width = 8, .height = 8, .right = true },", .says = "a row has no field \"right\"" },
    };
    for (zig_cases) |case| {
        var diagnostic: read.Diagnostic = .{};
        const text = try std.mem.concat(a, u8, &.{ "pub const Control = enum { a };\npub const form: riptide_form.Form = .{ .controls = &.{\n", case.row, "\n} };" });
        try testing.expectError(error.Unreadable, read.read(a, .zig, .{ text, "" }, &diagnostic));
        try testing.expect(std.mem.find(u8, diagnostic.message, case.says) != null);
    }
    const c_cases = [_]struct { value: []const u8, says: []const u8 }{
        .{ .value = "RIPTIDE_ANCHOR_LEFT + RIPTIDE_ANCHOR_TOP", .says = "joined by |, not +" },
        .{ .value = "RIPTIDE_ANCHOR_MIDDLE", .says = "RIPTIDE_ANCHOR_LEFT, TOP, RIGHT, BOTTOM or NONE" },
        .{ .value = "1", .says = "RIPTIDE_ANCHOR_LEFT, TOP, RIGHT, BOTTOM or NONE" },
    };
    for (c_cases) |case| {
        var diagnostic: read.Diagnostic = .{};
        const body = try std.mem.concat(a, u8, &.{ "static const RiptideControl f_controls[F_COUNT] = {\n    [F_A] = { .kind = RIPTIDE_LABEL, .width = 8, .height = 8, .anchor = ", case.value, " },\n};\nconst RiptideFormDesc f_form = { .controls = f_controls, .count = F_COUNT };\n" });
        try testing.expectError(error.Unreadable, read.read(a, .c, .{ body, "enum { F_A, F_COUNT };\nextern const RiptideFormDesc f_form;\n" }, &diagnostic));
        try testing.expect(std.mem.find(u8, diagnostic.message, case.says) != null);
    }
}

test "anchors and docks written: set, changed, taken out, and in a new row" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "hello/hello.form.zig", "hello/hello.form.c" }) |path| {
        const zig = std.mem.endsWith(u8, path, ".zig");
        const source = try example(a, path);
        var form = source.form;
        const controls = try a.dupe(Form.Control, source.form.controls);
        controls[0].anchor = .{ .none = true };
        controls[2].dock = .left;
        var added = controls[2];
        added.id = 99;
        added.name = if (zig) "more" else "HELLO_MORE";
        added.anchor = .{ .right = true, .bottom = true };
        added.dock = .none;
        form.controls = try std.mem.concat(a, Form.Control, &.{ controls, &.{added} });
        if (form.tab_order) |ids| form.tab_order = try std.mem.concat(a, u32, &.{ ids, &.{99} });
        const body = (try write.write(a, &source, &form))[0];
        const none, const left, const new = if (zig)
            .{ ".height = 20, .anchor = .{ .none = true } }", ".height = 20, .dock = .left }", ".height = 20, .anchor = .{ .right = true, .bottom = true } }" }
        else
            .{ ".height = 20, .anchor = RIPTIDE_ANCHOR_NONE }", ".height = 20, .dock = RIPTIDE_DOCK_LEFT }", ".height = 20, .anchor = RIPTIDE_ANCHOR_RIGHT | RIPTIDE_ANCHOR_BOTTOM }" };
        for ([_][]const u8{ none, left, new }) |want| try testing.expect(std.mem.find(u8, body, want) != null);
        const back = try files.update(a, &source, &form);
        try testing.expect(back.form.same(&form));
        // and back to the defaults: the fields go
        var off = back.form;
        const kept = try a.dupe(Form.Control, back.form.controls);
        kept[0].anchor = .{};
        off.controls = kept;
        const again = try write.write(a, &back, &off);
        try testing.expectEqualStrings(try replace(a, body, none, ".height = 20 }"), again[0]);
    }
}
