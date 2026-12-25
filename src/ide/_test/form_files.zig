//! Tests: a new form is named in a designer tab's query and shows there,
//! in the project's form language when its name has no ending; save as
//! moves a form to other files and keeps it; neither writes over files
//! that exist; the window asks about what is not saved, and saves it all.

const std = @import("std");
const designer_view = @import("../designer_view.zig");
const frame_test = @import("frame.zig");
const unsaved = @import("../unsaved.zig");
const Settings = @import("../../project/Settings.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;

test "ide form files: a new form named in the query, and not over a file that exists" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = try a.print(".zig-cache/tmp/{s}/n.form.zig", .{tmp.sub_path});
    const taken = try a.print(".zig-cache/tmp/{s}/t.form.c", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = "t.form.h", .data = "" });
    try tmp.dir.writeFile(io, .{ .sub_path = "u.form.zig", .data = "" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    for (0..2) |_| try f.step();
    try f.frame.queue.push("new_form", .{});
    for (0..3) |_| try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(designer_view.name, tab.view);
    const q = &(try f.frame.panel_frame.states.get(designer_view.TabState, tab.id)).query;
    try testing.expect(q.open and q.kind == .new_form);
    // with no project, Zig's ending, the name typed before it
    try testing.expectEqualStrings(".form.zig", q.text());

    try f.typeText(try a.print(".zig-cache/tmp/{s}/u", .{tmp.sub_path}));
    try f.key(.@"return", 0);
    try testing.expectEqual(@as(usize, 0), tab.expr.len);
    try testing.expect(std.mem.endsWith(u8, f.frame.status, "u.form.zig exists: open it, or give the new form another name."));

    try f.frame.queue.push("new_form", .{ .tab = tab.id, .string = taken });
    try f.step();
    try testing.expectEqual(@as(usize, 0), tab.expr.len);
    try testing.expect(std.mem.endsWith(u8, f.frame.status, "t.form.h exists: open it, or give the new form another name."));

    try f.frame.queue.push("new_form", .{ .tab = tab.id, .string = path });
    for (0..2) |_| try f.step();
    try testing.expectEqualStrings(path, tab.expr);
    const d = f.frame.targetDesign() orelse return error.TestUnexpectedResult;
    _ = try d.session.add(.button, 10, 10);
    try f.frame.queue.push("save", .{ .tab = tab.id });
    try f.step();
    const written = try tmp.dir.readFileAlloc(io, "n.form.zig", a, .limited(1 << 16));
    try testing.expect(std.mem.find(u8, written, "button1") != null);
}

test "ide form files: a new form without an ending is in the project's form language" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = "form_language: c\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try f.frame.queue.push("new_form", .{});
    for (0..3) |_| try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    const q = &(try f.frame.panel_frame.states.get(designer_view.TabState, tab.id)).query;
    try testing.expect(q.open and q.kind == .new_form);
    // the project's folder, made absolute, and C's ending after the cursor
    const start = q.text();
    try testing.expect(std.mem.endsWith(u8, start, try a.print("{s}{s}.form.c", .{ tmp.sub_path, std.Io.Dir.path.sep_str })));
    try testing.expectEqual(start.len - ".form.c".len, q.edit.cursor);

    try f.typeText("k");
    try f.key(.@"return", 0);
    for (0..2) |_| try f.step();
    try testing.expect(std.mem.endsWith(u8, tab.expr, try a.print("{s}{s}k.form.c", .{ tmp.sub_path, std.Io.Dir.path.sep_str })));
    try f.frame.queue.push("save", .{ .tab = tab.id });
    try f.step();
    _ = try tmp.dir.readFileAlloc(io, "k.form.c", a, .limited(1 << 16));
    _ = try tmp.dir.readFileAlloc(io, "k.form.h", a, .limited(1 << 16));
}

test "ide form files: save as moves the form to other files, and not over some that exist" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = try a.print(".zig-cache/tmp/{s}/s.form.zig", .{tmp.sub_path});
    const moved = try a.print(".zig-cache/tmp/{s}/m.form.c", .{tmp.sub_path});
    const taken = try a.print(".zig-cache/tmp/{s}/t.form.zig", .{tmp.sub_path});
    try tmp.dir.writeFile(io, .{ .sub_path = "t.form.zig", .data = "" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    const d = f.frame.targetDesign() orelse return error.TestUnexpectedResult;
    _ = try d.session.add(.button, 10, 10);

    try f.frame.queue.push("save_as", .{ .tab = tab.id });
    try f.step();
    const q = &(try f.frame.panel_frame.states.get(designer_view.TabState, tab.id)).query;
    try testing.expect(q.open and q.kind == .save_as);
    try testing.expectEqualStrings(path, q.text());

    try f.frame.queue.push("save_as", .{ .tab = tab.id, .string = taken });
    try f.step();
    try testing.expectEqualStrings(path, tab.expr);
    try testing.expect(d.session.dirty());

    try f.frame.queue.push("save_as", .{ .tab = tab.id, .string = moved });
    for (0..2) |_| try f.step();
    try testing.expectEqualStrings(moved, tab.expr);
    try testing.expect(!d.session.dirty());
    try testing.expect(f.frame.designs.find(moved) != null);
    const source = try tmp.dir.readFileAlloc(io, "m.form.c", a, .limited(1 << 16));
    try testing.expect(std.mem.find(u8, source, "button1") != null);
    _ = try tmp.dir.readFileAlloc(io, "m.form.h", a, .limited(1 << 16));
    // the first file was never written
    try testing.expectError(error.FileNotFound, tmp.dir.readFileAlloc(io, "s.form.zig", a, .limited(1 << 16)));
}

test "ide form files: what is not saved is asked about, and saved" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = try a.print(".zig-cache/tmp/{s}/q.form.zig", .{tmp.sub_path});

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open", .{ .string = path });
    for (0..3) |_| try f.step();
    try testing.expect(try unsaved.question(&f.frame, a) == null);
    const d = f.frame.targetDesign() orelse return error.TestUnexpectedResult;
    _ = try d.session.add(.button, 10, 10);
    try testing.expectEqualStrings("Save the changes to q.form.zig?", (try unsaved.question(&f.frame, a)) orelse return error.TestUnexpectedResult);
    try testing.expect(try unsaved.saveAll(&f.frame, a));
    try testing.expect(try unsaved.question(&f.frame, a) == null);
    _ = try tmp.dir.readFileAlloc(io, "q.form.zig", a, .limited(1 << 16));
}
