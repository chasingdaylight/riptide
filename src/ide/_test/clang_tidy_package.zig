//! Tests: clang-tidy where the project names none and `PATH` has none: the
//! status bar says so, a package's is run once installed, on the file open
//! then, and the project's own comes before it (#819); what the project's
//! `.clang-tidy` turns off stays off (#853).

const std = @import("std");
const rstd = @import("rstd");
const analysis_test = @import("analysis.zig");
const fake_files = @import("../../packages/_test/fake_files.zig");
const frame_test = @import("frame.zig");
const packages_test = @import("packages.zig");
const Settings = @import("../../project/Settings.zig");

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;

/// A clang-tidy that finds one thing, `what`, in every file.
fn script(comptime what: []const u8) []const u8 {
    return "@echo a.c:1:5: warning: " ++ what ++ " [clang-analyzer-core.NullDereference]\r\n";
}

/// Steps until the status bar holds `text`.
fn waitStatus(f: *Fixture, text: []const u8) !void {
    for (0..1000) |_| {
        try f.step();
        if (std.mem.find(u8, f.frame.status, text) != null) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

test "ide clang-tidy: a package's where none is found, and the project's before it" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const base = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const abs = try Io.Dir.cwd().realPathFileAlloc(io, base, a);
    try tmp.dir.createDirPath(io, "project");
    try tmp.dir.writeFile(io, .{ .sub_path = "project/a.c", .data = "int a;\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "project/own.cmd", .data = script("the project's") });

    // a script as the package's program
    var archive: rstd.zip.Archive = .init(a);
    try archive.add("bin/clang-tidy.cmd", script("the package's"));
    const zip = try archive.finish();
    var files: fake_files.Files = .{ .urls = &.{.{ fake_files.tidy_url, zip }} };
    const manifest = try std.mem.replaceOwned(u8, a, fake_files.tidy, "clang-tidy.exe", "clang-tidy.cmd");
    try tmp.dir.createDirPath(io, "local/index/packages/clang-tidy");
    try tmp.dir.writeFile(io, .{ .sub_path = "local/index/packages/clang-tidy/23.1.0.riptide_package", .data = try fake_files.withDownload(a, manifest, zip) });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    f.frame.analysis.on = true;
    f.frame.analysis.tidy_name = "riptide-no-such-clang-tidy";
    f.frame.packages.local = try Io.Dir.path.join(a, &.{ abs, "local" });
    f.frame.packages.fetcher = files.fetcher();
    try f.frame.queue.push("open_project", .{ .string = try a.print("{s}/project", .{base}) });
    try f.step();
    try f.frame.openFile(try a.print("{s}/project/a.c", .{base}));
    try waitStatus(&f, "clang-tidy could not be started: install its package");

    // installed, the file open is checked with it
    try f.frame.queue.push("install_package", .{ .string = "clang-tidy" });
    try packages_test.waitJob(&f);
    const found = try analysis_test.waitFor(&f, "the package's", 30);
    try testing.expectEqualStrings("clang-tidy", found.source);
    try testing.expectEqual(@as(u32, 1), found.line);
    const program = try f.frame.packages.clangTidy(a) orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, program, "packages\\clang-tidy\\23.1.0\\bin\\clang-tidy.cmd"));

    // the project's own comes first
    var settings: Settings = .init(testing.allocator);
    defer settings.deinit();
    settings.clang_tidy_program = try testing.allocator.dupe(u8, "./own.cmd");
    const text = try settings.write(testing.allocator);
    defer testing.allocator.free(text);
    try tmp.dir.writeFile(io, .{ .sub_path = "project/" ++ Settings.file_name, .data = text });
    const p = if (f.frame.projects.current) |*p| p else return error.TestUnexpectedResult;
    try p.reloadSettings(io);
    const doc = f.frame.documents.find(try a.print("{s}/project/a.c", .{base})) orelse return error.TestUnexpectedResult;
    doc.saves += 1;
    _ = try analysis_test.waitFor(&f, "the project's", 30);

    // it is asked for the file's configuration first, and keeps to it
    try tmp.dir.writeFile(io, .{ .sub_path = "project/.clang-tidy", .data = "Checks: '-clang-analyzer-deadcode.DeadStores'\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "project/own.cmd", .data = "@if \"%1\"==\"--dump-config\" (type .clang-tidy) else echo a.c:1:5: warning: with %*\r\n" });
    doc.saves += 1;
    _ = try analysis_test.waitFor(&f, "clang-analyzer-*,-clang-analyzer-deadcode.DeadStores,-clang-diagnostic-*", 30);

    try f.frame.queue.push("remove_package", .{ .string = "clang-tidy" });
    try packages_test.waitJob(&f);
    try testing.expectEqual(0, f.frame.packages.installed.len);
    try testing.expect(try f.frame.packages.clangTidy(a) == null);
}
