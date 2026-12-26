//! Tests: a form's file opens in a designer tab, which says where its
//! surface goes; the same form is one tab by any of its files; undo and
//! save act on the form; a file that gives no form says why; the toolbox
//! and the properties act on the form last focused.

const std = @import("std");
const core = @import("../../ui/core/__root__.zig");
const designer_view = @import("../designer_view.zig");
const frame_test = @import("frame.zig");
const kinds = @import("../../form/kinds.zig");
const properties_view = @import("../properties_view.zig");
const toolbox_view = @import("../toolbox_view.zig");
const Panel = @import("../../ui/panels/Panel.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const Tab = Panel.Tab;

test "ide designer: a form opens in a designer tab, placed, undone and saved" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = try a.print(".zig-cache/tmp/{s}/w.form.c", .{tmp.sub_path});
    const header = try a.print(".zig-cache/tmp/{s}/w.form.h", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const panel = f.frame.tree.focused;
    const tab = panel.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(designer_view.name, tab.view);
    try testing.expectEqual(@as(usize, 1), f.frame.placements.items.len);
    const d = f.frame.placements.items[0].design;
    try testing.expect(f.frame.placements.items[0].rect.size().x > 0);
    try testing.expectEqual(tab.id, f.frame.last_design_tab);

    // the header is the same form
    try f.frame.queue.push("open", .{ .string = header });
    try f.step();
    try testing.expectEqual(@as(usize, 1), panel.tabs.items.len);

    _ = try d.session.add(.button, 10, 10);
    try testing.expectEqualStrings("w.form.c *", try designer_view.title(a, tab, &f.frame));
    const seen = d.changes;
    try f.frame.queue.push("undo", .{ .tab = tab.id });
    try f.step();
    try testing.expectEqual(@as(usize, 0), d.session.controls.items.len);
    try testing.expect(d.changes != seen);
    try f.frame.queue.push("redo", .{ .tab = tab.id });
    try f.frame.queue.push("save", .{ .tab = tab.id });
    try f.step();
    try testing.expectEqualStrings("w.form.c", try designer_view.title(a, tab, &f.frame));
    const written = try tmp.dir.readFileAlloc(io, "w.form.c", a, .limited(1 << 16));
    try testing.expect(std.mem.find(u8, written, "button1") != null);

    // a press on the form, whose window takes it, closes an open menu
    try f.click(.left, "View");
    for (0..3) |_| try f.step();
    try testing.expect(f.h.state.anyCtxMenuIsOpen());
    d.pressed = true;
    try f.step();
    try testing.expect(f.h.state.is_animating);
    try f.step();
    try testing.expect(!f.h.state.anyCtxMenuIsOpen());
}

test "ide designer: a file that gives no form says why, and is read again when opened" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try arena.allocator().print(".zig-cache/tmp/{s}/bad.form.zig", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.form.zig", .data = "not a form\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    try testing.expectEqual(@as(usize, 0), f.frame.placements.items.len);
    const entry = f.frame.designs.find(path) orelse return error.TestUnexpectedResult;
    try testing.expect(entry.opened == .failed);

    // gone, it is a new form
    try tmp.dir.deleteFile(io, "bad.form.zig");
    try f.frame.queue.push("open", .{ .string = path });
    for (0..2) |_| try f.step();
    try testing.expectEqual(@as(usize, 1), f.frame.placements.items.len);
}

/// The panel and tab of the view `view`.
fn tabOf(f: *Fixture, view: []const u8) !struct { *Panel, *Tab } {
    var it: ?*Panel = f.frame.tree.root;
    while (it) |p| : (it = p.nextPre(f.frame.tree.root)) for (p.tabs.items) |t| {
        if (std.mem.eql(u8, t.view, view)) return .{ p, t };
    };
    return error.TestUnexpectedResult;
}

test "ide designer: the toolbox picks the tool of the form focused, and save from the properties writes it" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try arena.allocator().print(".zig-cache/tmp/{s}/t.form.zig", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    // tall enough for the toolbox's first rows
    f.h.size = .{ .x = 800, .y = 900 };
    f.frame.io = io;
    for (0..2) |_| try f.step();
    try testing.expect(f.frame.targetDesign() == null);
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const d = f.frame.targetDesign() orelse return error.TestUnexpectedResult;

    const toolbox = try tabOf(&f, toolbox_view.name);
    f.frame.tree.focusTab(toolbox[0], toolbox[1]);
    for (0..3) |_| try f.step();
    // Pointer is the first row, then Label and Button
    try f.click(.left, "###tool_2");
    try testing.expectEqual(kinds.Kind.label, d.tool orelse return error.TestUnexpectedResult);
    try testing.expectEqual(toolbox[0], f.frame.tree.focused);
    try f.key(.down, 0);
    try testing.expectEqual(kinds.Kind.button, d.tool orelse return error.TestUnexpectedResult);
    try f.click(.left, "###tool_1");
    try testing.expect(d.tool == null);

    _ = try d.session.add(.button, 10, 10);
    const props = try tabOf(&f, properties_view.name);
    try f.frame.queue.push("save", .{ .tab = props[1].id });
    try f.step();
    try testing.expect(!d.session.dirty());
    const written = try tmp.dir.readFileAlloc(io, "t.form.zig", arena.allocator(), .limited(1 << 16));
    try testing.expect(std.mem.find(u8, written, "button1") != null);
}

test "ide designer: undo while a field of the properties is edited leaves the form alone" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const path = try arena.allocator().print(".zig-cache/tmp/{s}/p.form.zig", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.h.size = .{ .x = 800, .y = 900 };
    f.frame.io = testing.io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const d = f.frame.targetDesign() orelse return error.TestUnexpectedResult;
    _ = try d.session.add(.button, 10, 10);
    const props = try tabOf(&f, properties_view.name);
    f.frame.tree.focusTab(props[0], props[1]);
    for (0..3) |_| try f.step();

    // a click on the name's field, then Return, edits it
    try f.click(.left, "###property_name");
    try f.key(.@"return", 0);
    try testing.expect(properties_view.fieldEdited(&f.frame, props[1].id));
    try f.typeText("x");
    try f.key(.z, core.wm.modifier.ctrl);
    try testing.expectEqual(@as(usize, 1), d.session.controls.items.len);
    try testing.expect(properties_view.fieldEdited(&f.frame, props[1].id));

    // once it is set, undo takes the form back
    try f.key(.@"return", 0);
    try testing.expect(!properties_view.fieldEdited(&f.frame, props[1].id));
    try testing.expectEqualStrings("x", d.session.controls.items[0].name);
    try f.key(.z, core.wm.modifier.ctrl);
    try testing.expectEqualStrings("button1", d.session.controls.items[0].name);
}
