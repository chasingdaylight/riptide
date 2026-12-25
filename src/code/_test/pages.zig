const std = @import("std");

const Form = @import("../../form/Form.zig");
const clip = @import("../clip.zig");
const files = @import("../files.zig");
const read = @import("../read.zig");
const write = @import("../write.zig");

const testing = std.testing;

const common = @import("common.zig");
const example = common.example;

const zig_text =
    \\pub const Control = enum { tabs, name, ok };
    \\pub const form: riptide_form.Form = .{ .controls = &.{
    \\    .{ .kind = .tabs, .width = 200, .height = 100, .pages = &.{ "General", "More" } },
    \\    .{ .kind = .textbox, .x = 10, .y = 30, .width = 80, .height = 20, .tab = @backingInt(Control.tabs), .page = 1 },
    \\    .{ .kind = .button, .x = 10, .y = 30, .width = 80, .height = 20, .tab = @backingInt( Control.tabs ), .page = 2 },
    \\} };
;
const c_body =
    \\static const RiptideControl f_controls[F_COUNT] = {
    \\    [F_TABS] = { .kind = RIPTIDE_TABS, .width = 200, .height = 100, .pages = (const WCHAR * []){L"General", L"More"}, .page_count = 2 },
    \\    [F_NAME] = { .kind = RIPTIDE_TEXTBOX, .x = 10, .y = 30, .width = 80, .height = 20, .tab = F_TABS, .page = 1 },
    \\    [F_OK] = { .kind = RIPTIDE_BUTTON, .x = 10, .y = 30, .width = 80, .height = 20, .tab = F_TABS, .page = 2 },
    \\};
    \\const RiptideFormDesc f_form = { .controls = f_controls, .count = F_COUNT };
;
const c_header =
    \\enum { F_TABS, F_NAME, F_OK, F_COUNT };
    \\extern const RiptideFormDesc f_form;
;

test "a tab control's pages and the pages of its controls read in both languages" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diagnostic: read.Diagnostic = .{};
    const zig = try read.read(a, .zig, .{ zig_text, "" }, &diagnostic);
    const c = try read.read(a, .c, .{ c_body, c_header }, &diagnostic);
    for ([_]*const Form{ &zig.form, &c.form }, [_][]const u8{ "tabs", "F_TABS" }) |form, tab| {
        try testing.expectEqual(2, form.controls[0].pages.len);
        try testing.expectEqualStrings("More", form.controls[0].pages[1]);
        try testing.expectEqualStrings(tab, form.controls[1].tab);
        try testing.expectEqual(1, form.controls[1].page);
        try testing.expectEqual(2, form.controls[2].page);
        try testing.expectEqual(null, form.problem());
    }
}

test "a tab control on a page of another reads in both languages" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diagnostic: read.Diagnostic = .{};
    const zig = try read.read(a, .zig, .{
        \\pub const Control = enum { outer, inner };
        \\pub const form: riptide_form.Form = .{ .controls = &.{
        \\    .{ .kind = .tabs, .width = 200, .height = 100, .pages = &.{ "A", "B" } },
        \\    .{ .kind = .tabs, .x = 10, .y = 30, .width = 80, .height = 60, .pages = &.{"C"}, .tab = @backingInt(Control.outer), .page = 2 },
        \\} };
        ,
        "",
    }, &diagnostic);
    const c = try read.read(a, .c, .{
        \\static const RiptideControl f_controls[F_COUNT] = {
        \\    [F_OUTER] = { .kind = RIPTIDE_TABS, .width = 200, .height = 100, .pages = (const WCHAR *[]){L"A", L"B"}, .page_count = 2 },
        \\    [F_INNER] = { .kind = RIPTIDE_TABS, .x = 10, .y = 30, .width = 80, .height = 60, .pages = (const WCHAR *[]){L"C"}, .page_count = 1, .tab = F_OUTER, .page = 2 },
        \\};
        \\const RiptideFormDesc f_form = { .controls = f_controls, .count = F_COUNT };
        ,
        \\enum { F_OUTER, F_INNER, F_COUNT };
        \\extern const RiptideFormDesc f_form;
    }, &diagnostic);
    for ([_]*const Form{ &zig.form, &c.form }) |form| {
        try testing.expectEqual(2, form.controls[1].page);
        try testing.expectEqual(null, form.problem());
    }
}

test "pages that are not right do not read" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const zig_cases = [_]struct { row: []const u8, says: []const u8 }{
        .{ .row = ".{ .kind = .label, .width = 8, .height = 8, .pages = &.{\"A\"} },", .says = "is not a tab control and has no pages" },
        .{ .row = ".{ .kind = .label, .width = 8, .height = 8, .tab = @backingInt(Control.t), .page = 3 },", .says = "is on no page of a tab control" },
        .{ .row = ".{ .kind = .label, .width = 8, .height = 8, .tab = @backingInt(Control.b), .page = 1 },", .says = "is on no page of a tab control" },
        .{ .row = ".{ .kind = .label, .width = 8, .height = 8, .tab = 0, .page = 1 },", .says = "@backingInt(Control.NAME)" },
        .{ .row = ".{ .kind = .label, .width = 8, .height = 8, .tab = @intFromEnum(Control.t), .page = 1 },", .says = "@backingInt(Control.NAME)" },
        .{ .row = ".{ .kind = .statusbar, .width = 8, .height = 8, .tab = @backingInt(Control.t), .page = 1 },", .says = "cannot be on a page" },
        .{ .row = ".{ .kind = .label, .width = 8, .height = 8, .page_count = 1 },", .says = "Zig's row has no field \"page_count\"" },
        .{ .row = ".{ .kind = .tabs, .width = 8, .height = 8, .pages = &.{\"X\"}, .tab = @backingInt(Control.b), .page = 1 },", .says = "is on a page of itself" },
    };
    for (zig_cases) |case| {
        var diagnostic: read.Diagnostic = .{};
        const text = try std.mem.concat(a, u8, &.{ "pub const Control = enum { t, b };\npub const form: riptide_form.Form = .{ .controls = &.{\n.{ .kind = .tabs, .width = 8, .height = 8, .pages = &.{ \"A\", \"B\" } },\n", case.row, "\n} };" });
        try testing.expectError(error.Unreadable, read.read(a, .zig, .{ text, "" }, &diagnostic));
        if (std.mem.find(u8, diagnostic.message, case.says) == null) {
            std.debug.print("said: {s}\n", .{diagnostic.message});
            return error.TestUnexpectedDiagnostic;
        }
    }
    const c_cases = [_]struct { fields: []const u8, says: []const u8 }{
        .{ .fields = ".pages = (const WCHAR *[]){L\"A\"}", .says = ".page_count = 1" },
        .{ .fields = ".pages = (const WCHAR *[]){L\"A\"}, .page_count = 2", .says = "so .page_count = 1" },
        .{ .fields = ".pages = (const char *[]){\"A\"}, .page_count = 1", .says = "the pages are (const WCHAR *[])" },
        .{ .fields = ".page_count = 1", .says = "no pages for .page_count to count" },
    };
    for (c_cases) |case| {
        var diagnostic: read.Diagnostic = .{};
        const body = try std.mem.concat(a, u8, &.{ "static const RiptideControl f_controls[F_COUNT] = {\n    [F_A] = { .kind = RIPTIDE_TABS, .width = 8, .height = 8, ", case.fields, " },\n};\nconst RiptideFormDesc f_form = { .controls = f_controls, .count = F_COUNT };\n" });
        try testing.expectError(error.Unreadable, read.read(a, .c, .{ body, "enum { F_A, F_COUNT };\nextern const RiptideFormDesc f_form;\n" }, &diagnostic));
        if (std.mem.find(u8, diagnostic.message, case.says) == null) {
            std.debug.print("said: {s}\n", .{diagnostic.message});
            return error.TestUnexpectedDiagnostic;
        }
    }
}

test "a tab control and the pages of controls written: set, changed, taken out, and in a new row" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "hello/hello.form.zig", "hello/hello.form.c" }) |path| {
        const zig = std.mem.endsWith(u8, path, ".zig");
        const source = try example(a, path);
        var form = source.form;
        const controls = try a.dupe(Form.Control, source.form.controls);
        var tabs = controls[2];
        tabs.id = 99;
        tabs.kind = .tabs;
        tabs.text = "";
        tabs.name = if (zig) "pages" else "HELLO_PAGES";
        tabs.pages = &.{ "One", "Two" };
        controls[0].tab = tabs.name;
        controls[0].page = 2;
        form.controls = try std.mem.concat(a, Form.Control, &.{ controls, &.{tabs} });
        if (form.tab_order) |ids| form.tab_order = try std.mem.concat(a, u32, &.{ ids, &.{99} });
        const body = (try write.write(a, &source, &form))[0];
        const on, const new = if (zig)
            .{ ".height = 20, .tab = @backingInt(Control.pages), .page = 2 }", ".kind = .tabs, .x = 100, .y = 50, .width = 120, .height = 20, .pages = &.{ \"One\", \"Two\" } }" }
        else
            .{ ".height = 20, .tab = HELLO_PAGES, .page = 2 }", ".kind = RIPTIDE_TABS, .x = 100, .y = 50, .width = 120, .height = 20, .pages = (const WCHAR *[]){L\"One\", L\"Two\"}, .page_count = 2 }" };
        for ([_][]const u8{ on, new }) |want| {
            if (std.mem.find(u8, body, want) == null) {
                std.debug.print("wrote: {s}\n", .{body});
                return error.TestNotWritten;
            }
        }
        const back = try files.update(a, &source, &form);
        try testing.expect(back.form.same(&form));
        // a page fewer and the control off its page
        var less = back.form;
        const kept = try a.dupe(Form.Control, back.form.controls);
        kept[0].tab = "";
        kept[0].page = 0;
        kept[kept.len - 1].pages = &.{"One"};
        less.controls = kept;
        const again = try files.update(a, &back, &less);
        try testing.expect(again.form.same(&less));
        try testing.expect(std.mem.find(u8, again.texts[0], ".page = ") == null);
        const one = if (zig) ".pages = &.{\"One\"} }" else ".pages = (const WCHAR *[]){L\"One\"}, .page_count = 1 }";
        try testing.expect(std.mem.find(u8, again.texts[0], one) != null);
    }
}

test "copied without their tab control, controls leave its page" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var diagnostic: read.Diagnostic = .{};
    const zig = try read.read(a, .zig, .{ zig_text, "" }, &diagnostic);
    const text = try clip.write(a, .zig, zig.form.controls[1..]);
    const pasted = try clip.parse(a, text);
    try testing.expectEqual(2, pasted.len);
    for (pasted) |control| try testing.expectEqual(0, control.page);
    // with it, they stay on its pages
    const all = try clip.parse(a, try clip.write(a, .c, zig.form.controls));
    try testing.expectEqual(2, all[2].page);
}
