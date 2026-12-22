const std = @import("std");

const Form = @import("../../form/Form.zig");
const read = @import("../read.zig");

const testing = std.testing;

const common = @import("common.zig");
const example = common.example;
const replace = common.replace;
const controls = common.controls;
const expectWritten = common.expectWritten;

test "the form's events and a control's new ones, written in both languages" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "hello/hello.form.zig", "hello/hello.form.c" }) |path| {
        const zig = std.mem.endsWith(u8, path, ".zig");
        const source = try example(a, path);
        var form = source.form;
        const changed = try controls(a, &source);
        changed[1].handlers.set(.got_focus, if (zig) "focused" else "hello_focused");
        form.controls = changed;
        form.handlers.set(.load, "");
        form.handlers.set(.resize, if (zig) "relayout" else "hello_relayout");
        var body = source.texts[0];
        var header = source.texts[1];
        if (zig) {
            body = try replace(a, body, "    .load = handlers.greet,\n", "    .resize = handlers.relayout,\n");
            body = try replace(a, body, ".change = handlers.greet },", ".change = handlers.greet, .got_focus = handlers.focused },");
        } else {
            body = try replace(a, body, "    .load = hello_greet,\n", "    .resize = hello_relayout,\n");
            body = try replace(a, body, ".change = hello_greet },", ".change = hello_greet, .got_focus = hello_focused },");
            // the form's handlers are declared before the controls'
            header = try replace(a, header, "void hello_close(RiptideForm *form);\n", "void hello_close(RiptideForm *form);\nvoid hello_relayout(RiptideForm *form);\nvoid hello_focused(RiptideForm *form);\n");
        }
        try expectWritten(a, &source, &form, body, header);
    }
}

test "C: a function no handler names any more loses its declaration" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = try example(a, "hello/hello.form.c");
    var form = source.form;
    const changed = try controls(a, &source);
    changed[1].handlers.set(.change, "");
    form.controls = changed;
    // still named by the form's load
    try expectWritten(a, &source, &form, try replace(a, source.texts[0], ", .change = hello_greet", ""), source.texts[1]);
    form.handlers.set(.load, "");
    const body = try replace(a, try replace(a, source.texts[0], ", .change = hello_greet", ""), "    .load = hello_greet,\n", "");
    try expectWritten(a, &source, &form, body, try replace(a, source.texts[1], "void hello_greet(RiptideForm *form);\n", ""));
}

fn expectUnreadable(language: enum { zig, c }, body: []const u8, header: []const u8, says: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var diagnostic: read.Diagnostic = .{};
    const result = read.read(arena.allocator(), if (language == .zig) .zig else .c, .{ body, header }, &diagnostic);
    try testing.expectError(error.Unreadable, result);
    if (std.mem.find(u8, diagnostic.message, says) == null) {
        std.debug.print("said: {s}\n", .{diagnostic.message});
        return error.TestUnexpectedDiagnostic;
    }
}

test "events read only where they belong" {
    const zig_head = "pub const Control = enum { a };\npub const form: riptide_form.Form = .{\n";
    try expectUnreadable(.zig, zig_head ++ "    .controls = &.{ .{ .kind = .label, .width = 8, .height = 8, .got_focus = handlers.f } },\n};", "", "control \"a\" has no event \"got_focus\"");
    try expectUnreadable(.zig, zig_head ++ "    .controls = &.{ .{ .kind = .button, .width = 8, .height = 8, .load = handlers.f } },\n};", "", "a row has no field \"load\"");
    try expectUnreadable(.zig, zig_head ++ "    .resize = 3,\n    .controls = &.{ .{ .kind = .label, .width = 8, .height = 8 } },\n};", "", "handlers.NAME");
    const c_body =
        \\static const RiptideControl f_controls[F_COUNT] = {
        \\    [F_A] = { .kind = RIPTIDE_LABEL, .width = 8, .height = 8 },
        \\};
        \\const RiptideFormDesc f_form = { .load = F_A, .controls = f_controls, .count = F_COUNT };
    ;
    const c_header =
        \\enum { F_A, F_COUNT };
        \\extern const RiptideFormDesc f_form;
    ;
    try expectUnreadable(.c, c_body, c_header, "\"F_A\" names both a control and a function");
}

test "the form's events read in both languages" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "hello/hello.form.zig", "hello/hello.form.c" }) |path| {
        const source = try example(a, path);
        const greet = if (std.mem.endsWith(u8, path, ".zig")) "greet" else "hello_greet";
        try testing.expectEqualStrings(greet, source.form.handlers.get(.load));
        try testing.expectEqualStrings("", source.form.handlers.get(.resize));
    }
    var problem: Form = .{};
    problem.handlers.set(.resize, "9lives");
    const found = problem.problem() orelse return error.TestExpectedProblem;
    try testing.expectEqualDeep(Form.Problem{ .bad_name = "9lives" }, found);
}

test "key, character and closing handlers, written with their own signatures" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    for ([_][]const u8{ "hello/hello.form.zig", "hello/hello.form.c" }) |path| {
        const zig = std.mem.endsWith(u8, path, ".zig");
        const source = try example(a, path);
        var form = source.form;
        const changed = try controls(a, &source);
        changed[1].handlers.set(.key_down, if (zig) "keyed" else "hello_keyed");
        changed[1].handlers.set(.character, if (zig) "typed" else "hello_typed");
        form.controls = changed;
        form.handlers.set(.closing, if (zig) "mayClose" else "hello_may_close");
        var body = source.texts[0];
        var header = source.texts[1];
        if (zig) {
            body = try replace(a, body, "    .load = handlers.greet,\n", "    .load = handlers.greet,\n    .closing = handlers.mayClose,\n");
            body = try replace(a, body, ".change = handlers.greet },", ".change = handlers.greet, .key_down = handlers.keyed, .character = handlers.typed },");
        } else {
            body = try replace(a, body, "    .load = hello_greet,\n", "    .load = hello_greet,\n    .closing = hello_may_close,\n");
            body = try replace(a, body, ".change = hello_greet },", ".change = hello_greet, .key_down = hello_keyed, .character = hello_typed },");
            header = try replace(a, header, "void hello_close(RiptideForm *form);\n", "void hello_close(RiptideForm *form);\n" ++
                "bool hello_may_close(RiptideForm *form);\n" ++
                "bool hello_keyed(RiptideForm *form, UINT key);\n" ++
                "bool hello_typed(RiptideForm *form, WCHAR character);\n");
        }
        try expectWritten(a, &source, &form, body, header);
    }
}

test "C: a declaration follows its function when the event it handles takes other things" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const source = try example(a, "hello/hello.form.c");
    var form = source.form;
    const changed = try controls(a, &source);
    changed[1].handlers.set(.change, "");
    form.controls = changed;
    form.handlers.set(.load, "");
    form.handlers.set(.closing, "hello_greet");
    var body = try replace(a, source.texts[0], ", .change = hello_greet", "");
    body = try replace(a, body, "    .load = hello_greet,\n", "    .closing = hello_greet,\n");
    const header = try replace(a, source.texts[1], "void hello_greet(RiptideForm *form);\n", "bool hello_greet(RiptideForm *form);\n");
    try expectWritten(a, &source, &form, body, header);
}

test "one function cannot handle events that take or give different things" {
    var form: Form = .{};
    form.handlers.set(.load, "start");
    form.handlers.set(.closing, "start");
    const found = form.problem() orelse return error.TestExpectedProblem;
    try testing.expectEqualDeep(Form.Problem{ .mixed_handler = "start" }, found);
    try testing.expectEqual(null, form.signatureOf("nothing"));
}
