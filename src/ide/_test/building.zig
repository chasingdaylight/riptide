//! Tests: the project built from the IDE by the Zig that runs these tests,
//! on a small project that prints and fails on purpose: its output in the
//! Output view's text, its problem listed, as a note on its line, and gone
//! to; a place in a file found by `find_code_location`; the Build menu's
//! commands grayed while they have nothing to act on.

const std = @import("std");
const availability = @import("../availability.zig");
const frame_test = @import("frame.zig");
const broken = @import("../../project/_test/building.zig");
const problems = @import("../problems.zig");
const text_view = @import("../text_view.zig");
const Availability = @import("../../ui/commands/Availability.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;

/// Steps until the build ends, for three minutes at most.
fn waitBuilt(f: *Fixture) !void {
    for (0..9000) |_| {
        try f.step();
        const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
        if (!p.build.running() and p.build.end != null and f.frame.output.ended) return;
        try (Io.Clock.Duration{ .raw = .fromMilliseconds(20), .clock = .awake }).sleep(testing.io);
    }
    return error.Timeout;
}

/// Whether the command `name` can run, as the menus and the palette show it.
fn enabled(f: *Fixture, name: []const u8) bool {
    return Availability.of(availability.of(&f.frame), name).enabled;
}

/// The cursor's row and column in the focused text tab.
fn cursorPoint(f: *Fixture) !struct { path: []const u8, row: u64, column: u64 } {
    const t = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    const d = f.frame.documents.find(t.expr) orelse return error.TestUnexpectedResult;
    const pt = d.buf.pointOf(d.buf.primarySelection().cursor);
    return .{ .path = t.expr, .row = pt.row, .column = pt.column };
}

test "ide build: a failing build's output, its problem as a note, and going to it" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try broken.makeBroken(io, tmp.dir);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    try f.frame.queue.push("open_project", .{ .string = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}) });
    try f.step();
    try f.frame.queue.push("build", .{});
    try waitBuilt(&f);

    const out = try f.frame.output.buf.slice(a, .{ .min = 0, .max = f.frame.output.buf.len() });
    try testing.expect(std.mem.find(u8, out, "build") != null);
    try testing.expect(std.mem.find(u8, out, "compile exe broken") != null);
    try testing.expect(std.mem.find(u8, out, "Failed with exit code") != null);
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "Failed with exit code"));
    const found = try problems.list(&f.frame);
    try testing.expect(found.len >= 1);
    try testing.expectEqual(problems.Severity.@"error", found[0].severity);
    try testing.expect(enabled(&f, "next_problem") and enabled(&f, "prev_problem") and enabled(&f, "clear_output"));
    try testing.expect(!enabled(&f, "stop_build"));

    // the next problem opens its file at its line and column, its note on the line
    try f.frame.queue.push("next_problem", .{});
    for (0..3) |_| try f.step();
    const at = try cursorPoint(&f);
    try testing.expect(std.mem.endsWith(u8, at.path, "main.zig"));
    try testing.expectEqual(@as(u64, 1), at.row);
    try testing.expectEqual(@as(u64, 4), at.column);
    try testing.expect(std.mem.startsWith(u8, f.frame.status, "error: "));
    const notes = try problems.notesOf(&f.frame, a, at.path);
    try testing.expectEqual(@as(usize, 1), notes.len);
    try testing.expectEqual(@as(u64, 1), notes[0].line);
    try testing.expectEqual(problems.current(&f.frame), 0);

    // the one before goes round to the same, the only one
    try f.frame.queue.push("prev_problem", .{});
    try f.step();
    try testing.expectEqual(problems.current(&f.frame), 0);

    // clearing the output forgets the problems
    try f.frame.queue.push("clear_output", .{});
    try f.step();
    try testing.expectEqual(@as(u64, 0), f.frame.output.buf.len());
    try testing.expectEqual(@as(usize, 0), (try problems.list(&f.frame)).len);
    try testing.expect(!enabled(&f, "next_problem") and !enabled(&f, "prev_problem") and !enabled(&f, "clear_output"));
    try testing.expect(enabled(&f, "build") and enabled(&f, "run_program"));
    try f.frame.queue.push("next_problem", .{});
    try f.step();
    try testing.expectEqualStrings("No problems", f.frame.status);
}

test "ide build: find_code_location, stop_build with nothing building, a folder with no build" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try tmp.dir.writeFile(io, .{ .sub_path = "notes.txt", .data = "one\ntwo\nthree four\n" });
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    try f.frame.queue.push("find_code_location", .{ .string = try a.print("{s}/notes.txt:3:7", .{root}) });
    for (0..3) |_| try f.step();
    const at = try cursorPoint(&f);
    try testing.expect(std.mem.endsWith(u8, at.path, "notes.txt"));
    try testing.expectEqual(@as(u64, 2), at.row);
    try testing.expectEqual(@as(u64, 6), at.column);
    const t = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings(text_view.name, t.view);

    try testing.expect(!enabled(&f, "stop_build"));
    try f.frame.queue.push("stop_build", .{});
    try f.step();
    try testing.expectEqualStrings("Nothing is building", f.frame.status);
    try f.frame.queue.push("build", .{});
    try f.step();
    try testing.expectEqualStrings("Not built: the project's folder has no build.zig", f.frame.status);
}

test "ide build: its end leaves what was said of a reload standing" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    const fr = &f.frame;
    fr.sayForWindow("The interface was reloaded");
    fr.endStatus("Succeeded");
    try testing.expectEqualStrings("Succeeded. The interface was reloaded", fr.status);
    // said once
    fr.endStatus("Succeeded");
    try testing.expectEqualStrings("Succeeded", fr.status);
    fr.sayForWindow("The interface was reloaded");
    fr.status = "Build";
    fr.endStatus("Succeeded");
    try testing.expectEqualStrings("Succeeded", fr.status);
}
