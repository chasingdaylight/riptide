//! Tests: the analysis in the background, with the Zig that builds the
//! tests: a check build when a Zig file is opened, `zig ast-check` of its
//! text as it is edited, and a check turned off.

const std = @import("std");
const build_options = @import("build_options");
const frame_test = @import("frame.zig");
const problems = @import("../problems.zig");
const Settings = @import("../../project/Settings.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const Problem = problems.Problem;

/// Steps until a problem's message holds `text`, for `seconds` at most.
pub fn waitFor(f: *Fixture, text: []const u8, seconds: u32) !Problem {
    for (0..seconds * 100) |_| {
        try f.step();
        for (try problems.list(&f.frame)) |p| if (std.mem.find(u8, p.message, text) != null) return p;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

fn writeSettings(io: Io, dir: Io.Dir, ast_check: bool) !void {
    var settings: Settings = .init(testing.allocator);
    defer settings.deinit();
    settings.zig = try testing.allocator.dupe(u8, build_options.zig_exe);
    settings.analysis.setPresent(.ast_check, ast_check);
    const text = try settings.write(testing.allocator);
    defer testing.allocator.free(text);
    try dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = text });
}

test "ide analysis: a check build, ast-check as the text changes, and a check turned off" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try writeSettings(io, tmp.dir, true);
    try tmp.dir.writeFile(io, .{ .sub_path = "build.zig", .data =
        \\const std = @import("std");
        \\pub fn build(b: *std.Build) void {
        \\    const exe = b.addExecutable(.{ .name = "a", .root_module = b.createModule(.{ .root_source_file = b.path("a.zig"), .target = b.graph.host }) });
        \\    b.step("check", "Check it compiles").dependOn(&exe.step);
        \\}
        \\
    });
    // a type error, which only a build finds
    try tmp.dir.writeFile(io, .{ .sub_path = "a.zig", .data = "pub fn main() void {\n    const x: u8 = \"a\";\n    _ = x;\n}\n" });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    f.frame.analysis.on = true;
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    try f.frame.queue.push("open_project", .{ .string = root });
    try f.step();
    const path = try a.print("{s}/a.zig", .{root});
    try f.frame.openFile(path);
    const built = try waitFor(&f, "expected type 'u8'", 120);
    try testing.expectEqualStrings("check build", built.source);
    try testing.expectEqual(@as(u32, 2), built.line);
    const word = "expected type 'u8'";

    // the text edited and not saved, it stays on its text, here and on its line
    const edited = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    try edited.buf.replace(.{ .min = 0, .max = 0 }, "// above\n\n");
    edited.buf.closeStep();
    const moved = try waitFor(&f, word, 1);
    try testing.expectEqual(4, moved.line);
    try testing.expectEqual(built.column, moved.column);
    for (try problems.notesOf(&f.frame, a, path)) |n| if (std.mem.find(u8, n.message, word) != null) try testing.expectEqual(3, n.line);
    try edited.buf.replace(.{ .min = edited.buf.lineStart(3), .max = edited.buf.lineStart(3) + 3 }, "");
    try testing.expectEqual(built.column - 3, (try waitFor(&f, word, 1)).column);
    try testing.expect(try edited.buf.undo());
    try testing.expect(try edited.buf.undo());
    try testing.expectEqual(2, (try waitFor(&f, word, 1)).line);

    // a syntax error not saved, which ast-check finds in the text
    const doc = f.frame.documents.find(path) orelse return error.TestUnexpectedResult;
    try doc.buf.replace(.{ .min = 0, .max = doc.buf.len() }, "const a = 1\n");
    const found = try waitFor(&f, "expected ';' after declaration", 30);
    try testing.expectEqualStrings("ast-check", found.source);
    try testing.expectEqual(@as(u32, 1), found.line);
    const abs = try Io.Dir.path.resolveAlloc(a, &.{ try std.process.currentPathAlloc(io, a), path });
    try testing.expectEqualStrings(abs, found.path);

    // turned off, its problems go
    try writeSettings(io, tmp.dir, false);
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    try p.reloadSettings(io);
    try f.step();
    for (try problems.list(&f.frame)) |q| try testing.expect(!std.mem.eql(u8, q.source, "ast-check"));
}
