//! Tests: a project opened on a small folder the test makes: its tree,
//! its files and forms, its settings and compilation database, and its
//! build's steps listed by the Zig that runs these tests.

const std = @import("std");
const build_options = @import("build_options");
const Project = @import("../Project.zig");
const Settings = @import("../Settings.zig");

const testing = std.testing;
const Io = std.Io;

const build_zig =
    \\const std = @import("std");
    \\pub fn build(b: *std.Build) void {
    \\    _ = b.step("hello", "Says hello");
    \\}
    \\
;

/// Makes the small project in `dir`.
pub fn makeProject(io: Io, dir: Io.Dir) !void {
    try dir.writeFile(io, .{ .sub_path = "build.zig", .data = build_zig });
    try dir.createDirPath(io, "src/ui");
    try dir.createDirPath(io, ".git");
    try dir.writeFile(io, .{ .sub_path = "src/main.zig", .data = "pub fn main() void {}\n" });
    try dir.writeFile(io, .{ .sub_path = "src/ui/hello.form.zig", .data = "" });
    try dir.writeFile(io, .{ .sub_path = "src/ui/dlg.form.c", .data = "" });
    try dir.writeFile(io, .{ .sub_path = "src/ui/dlg.form.h", .data = "" });
    try dir.writeFile(io, .{ .sub_path = "src/ui/lone.form.h", .data = "" });
    try dir.writeFile(io, .{ .sub_path = ".hidden", .data = "" });
    try dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = "form_language: c\nrun_step: hello\n" });
    try dir.writeFile(io, .{ .sub_path = "compile_commands.json", .data = "[{\"directory\": \".\", \"file\": \"src/x.c\", \"arguments\": [\"zig\", \"-Iinc\"]}]" });
}

test "project: the tree opens folders, lists files and forms, reads its files" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try makeProject(io, tmp.dir);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const root = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});

    var p = try Project.open(testing.allocator, io, root);
    defer p.deinit();
    try testing.expectEqualStrings(&tmp.sub_path, p.name);
    try testing.expectEqual(Settings.Language.c, p.settings.form_language);
    try testing.expectEqualStrings("hello", p.settings.runStep());
    try testing.expectEqualStrings("zig", p.zig());
    try testing.expect(p.hasBuild(io));

    // folders first, hidden entries left out as asked, `.git` always, closed folders not read
    var rows = try p.tree.rows(a, io, .{ .show_ignored = false });
    try testing.expectEqual(@as(usize, 4), rows.len);
    try testing.expectEqualStrings("src", rows[0].node.name);
    try testing.expectEqualStrings("build.zig", rows[1].node.name);
    try testing.expectEqualStrings("compile_commands.json", rows[2].node.name);
    try testing.expectEqualStrings(Settings.file_name, rows[3].node.name);
    rows[0].node.open = true;
    rows = try p.tree.rows(a, io, .{ .show_ignored = false });
    try testing.expectEqual(@as(usize, 6), rows.len);
    try testing.expectEqualStrings("ui", rows[1].node.name);
    try testing.expectEqual(@as(usize, 1), rows[1].depth);
    try testing.expectEqualStrings("main.zig", rows[2].node.name);
    try testing.expectEqualStrings(try p.pathOf(a, "src" ++ std.fs.path.sep_str ++ "main.zig"), rows[2].path);

    // a file written since shows after a refresh, with the folder still open
    try tmp.dir.writeFile(io, .{ .sub_path = "src/new.zig", .data = "" });
    p.markStale();
    rows = try p.tree.rows(a, io, .{ .show_ignored = false });
    try testing.expectEqual(@as(usize, 7), rows.len);
    try testing.expectEqualStrings("new.zig", rows[3].node.name);

    const all = try p.files(io);
    try testing.expectEqual(@as(usize, 9), all.len);
    const forms = try p.forms(a, io);
    try testing.expectEqual(@as(usize, 3), forms.len);
    try testing.expect(std.mem.endsWith(u8, forms[0], "dlg.form.c"));
    try testing.expect(std.mem.endsWith(u8, forms[1], "hello.form.zig"));
    try testing.expect(std.mem.endsWith(u8, forms[2], "lone.form.h"));

    const flags = (try p.flagsOf(a, "src/x.c")) orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("inc", flags.include_paths[0]);
}

test "project: the build's steps are listed by its Zig, on a thread" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = testing.io;
    try makeProject(io, tmp.dir);
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const root = try arena.allocator().print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    // the settings name the Zig, as there is none on PATH here
    const settings = try arena.allocator().print("zig: \"{f}\"\n", .{std.zig.fmtString(build_options.zig_exe)});
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = settings });

    var p = try Project.open(testing.allocator, io, root);
    defer p.deinit();
    try testing.expectEqualStrings(build_options.zig_exe, p.zig());
    try p.listSteps(io, .{});
    try testing.expect(p.steps == .listing);
    try waitListed(io, &p);
    const list = switch (p.steps) {
        .listed => |l| l,
        else => return error.TestUnexpectedResult,
    };
    try testing.expectEqual(@as(usize, 3), list.len);
    try testing.expectEqualStrings("hello", list[2].name);
    try testing.expectEqualStrings("Says hello", list[2].description);
    try testing.expectEqualStrings("install", p.defaultStep() orelse "");

    // a Zig that is not there says so
    try tmp.dir.writeFile(io, .{ .sub_path = Settings.file_name, .data = "zig: \"no-such-zig-here.exe\"\n" });
    try p.reloadSettings(io);
    try p.listSteps(io, .{});
    try waitListed(io, &p);
    const why = switch (p.steps) {
        .failed => |w| w,
        else => return error.TestUnexpectedResult,
    };
    try testing.expect(std.mem.startsWith(u8, why, "no-such-zig-here.exe could not be started"));
}

/// Polls until the listing ends, for two minutes at most.
fn waitListed(io: Io, p: *Project) !void {
    for (0..6000) |_| {
        if (try p.poll()) return;
        try (Io.Clock.Duration{ .raw = .fromMilliseconds(20), .clock = .awake }).sleep(io);
    }
    return error.Timeout;
}
