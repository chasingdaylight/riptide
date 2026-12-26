//! Tests: the Packages view on an index cached in a temporary folder, with
//! downloads from files of the test's own: install, update and remove from
//! its buttons; the `package_index` setting; an installed package's server
//! for a project that names none, else the one carried, and the status
//! bar's offer of one.

const std = @import("std");
const rstd = @import("rstd");
const build_options = @import("build_options");
const fnt = rstd.rgl.font.cache;
const icons = @import("../../ui/icons/__root__.zig");
const fake_files = @import("../../packages/_test/fake_files.zig");
const frame_test = @import("frame.zig");
const packages_view = @import("../packages_view.zig");
const Fake = @import("fake_pty.zig").Fake;
const terminal_view = @import("../terminal_view.zig");
const view_tabs = @import("../view_tabs.zig");
const Packages = @import("../packages.zig").Packages;

const testing = std.testing;
const Io = std.Io;
const Fixture = frame_test.Fixture;
const Allocator = std.mem.Allocator;

/// Steps until no package job runs, for five seconds at most.
pub fn waitJob(f: *Fixture) !void {
    for (0..500) |_| {
        try f.step();
        if (f.frame.packages.job == null) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}

/// Writes `text` as the cached index's manifest of zls at `version`.
fn cache(io: Io, dir: Io.Dir, version: []const u8, text: []const u8) !void {
    var buf: [128]u8 = undefined;
    try dir.createDirPath(io, "local/index/packages/zls");
    try dir.writeFile(io, .{ .sub_path = try std.fmt.bufPrint(&buf, "local/index/packages/zls/{s}.riptide_package", .{version}), .data = text });
}

test "ide packages: the view installs, updates and removes from the cached index" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const local = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);

    var archive: rstd.zip.Archive = .init(a);
    try archive.add("zls.exe", "not a program");
    const zip = try archive.finish();
    const v2_url = "https://github.com/zigtools/zls/releases/download/0.17.2/zls-x86_64-windows.zip";
    var files: fake_files.Files = .{ .urls = &.{ .{ fake_files.zls_url, zip }, .{ v2_url, zip } } };
    try cache(io, tmp.dir, "0.17.1", try fake_files.fakeManifest(a, zip));

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    f.frame.packages.local = try Io.Dir.path.join(a, &.{ local, "local" });
    f.frame.packages.fetcher = files.fetcher();
    _ = try view_tabs.show(&f.frame, packages_view.name);
    try f.step();
    try f.step();
    try testing.expectEqual(1, f.frame.packages.index.entries.len);
    // a cached index is not fetched again on its own
    try testing.expect(f.frame.packages.job == null);

    try f.click(.left, "###install_package_zls");
    try waitJob(&f);
    try testing.expectEqualStrings("ZLS 0.17.1 installed", f.frame.status);
    try testing.expectEqual(1, f.frame.packages.installed.len);
    try testing.expect(std.mem.endsWith(u8, ((try f.frame.packages.serverFor(a, .zig)) orelse return error.TestUnexpectedResult).program, "zls\\0.17.1\\zls.exe"));

    // a newer version in the index: Update installs it in the old one's place
    const v2 = try std.mem.replaceOwned(u8, a, try fake_files.fakeManifest(a, zip), "0.17.1", "0.17.2");
    try cache(io, tmp.dir, "0.17.2", v2);
    try f.frame.queue.push("refresh_packages", .{});
    // no git and no GitHub archive for a file address: the refresh fails, the cache is read again
    f.frame.packages.address = try testing.allocator.dupe(u8, "file:///nowhere");
    try waitJob(&f);
    try testing.expectEqual(2, f.frame.packages.index.entries.len);
    try f.step();
    // the narrow panel of the test window shows the Update button past its edge
    try f.frame.queue.push("update_package", .{ .string = "zls" });
    try waitJob(&f);
    try testing.expectEqualStrings("ZLS 0.17.2 installed", f.frame.status);
    try testing.expectEqual(1, f.frame.packages.installed.len);
    try testing.expectEqualStrings("0.17.2", f.frame.packages.installed[0].manifest.version_text);

    try f.click(.left, "###remove_package_zls");
    try waitJob(&f);
    try testing.expectEqualStrings("zls removed", f.frame.status);
    try testing.expectEqual(0, f.frame.packages.installed.len);
}

test "ide packages: a font package's font is a fallback font once installed, until removed" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const local = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    // any font does for the download
    var files: fake_files.Files = .{ .urls = &.{.{ fake_files.font_url, icons.font_data }} };
    try tmp.dir.createDirPath(io, "local/index/packages/noto-sans-jp");
    try tmp.dir.writeFile(io, .{ .sub_path = "local/index/packages/noto-sans-jp/2.4.0.riptide_package", .data = try fake_files.withDownload(a, fake_files.font, icons.font_data) });

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    f.frame.packages.local = try Io.Dir.path.join(a, &.{ local, "local" });
    f.frame.packages.fetcher = files.fetcher();
    try f.step();
    try f.step();
    // the two RIPTIDE carries
    try testing.expectEqual(2, f.cache.fallbacks.items.len);
    try f.frame.queue.push("install_package", .{ .string = "noto-sans-jp" });
    try waitJob(&f);
    try f.step();
    try testing.expectEqualStrings("Noto Sans JP 2.4.0 installed", f.frame.status);
    try testing.expectEqual(3, f.cache.fallbacks.items.len);
    const first: fnt.Tag = f.cache.fallbacks.items[0];
    try testing.expect(std.mem.endsWith(u8, f.cache.pathFromTag(first), "noto-sans-jp\\2.4.0\\NotoSansJP-Regular.otf"));
    try f.frame.queue.push("remove_package", .{ .string = "noto-sans-jp" });
    try waitJob(&f);
    try f.step();
    try testing.expectEqual(2, f.cache.fallbacks.items.len);
}

test "ide packages: a shell package's profile once installed, kept while a terminal runs it" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const local = try Io.Dir.cwd().realPathFileAlloc(io, try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path}), a);
    var archive: rstd.zip.Archive = .init(a);
    try archive.add("pwsh.exe", "not a program");
    const zip = try archive.finish();
    var files: fake_files.Files = .{ .urls = &.{.{ fake_files.shell_url, zip }} };
    try tmp.dir.createDirPath(io, "local/index/packages/powershell");
    try tmp.dir.writeFile(io, .{ .sub_path = "local/index/packages/powershell/7.7.1.riptide_package", .data = try fake_files.withDownload(a, fake_files.shell, zip) });

    var pty: Fake = .{};
    defer pty.deinit();
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    f.frame.terminals.starter = .{ .ctx = &pty, .start = Fake.start };
    f.frame.terminals.profiles.setHost("system");
    f.frame.packages.local = try Io.Dir.path.join(a, &.{ local, "local" });
    f.frame.packages.fetcher = files.fetcher();
    try f.step();
    const profiles = &f.frame.terminals.profiles;
    try testing.expect(profiles.find("PowerShell") == null);
    try f.frame.queue.push("install_package", .{ .string = "powershell" });
    try waitJob(&f);
    try testing.expectEqualStrings("PowerShell 7.7.1 installed", f.frame.status);
    const p = profiles.find("PowerShell") orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.endsWith(u8, p.command, "\\local\\packages\\powershell\\7.7.1\\pwsh.exe\" \"-NoLogo\""));

    // a terminal of it holds the package, until it ends
    const tab = try view_tabs.show(&f.frame, terminal_view.name);
    try f.frame.tree.setTabExpr(tab, "PowerShell");
    try f.step();
    try f.step();
    try testing.expectEqualStrings(p.command, pty.command);
    try testing.expectEqual(1, pty.env.len);
    try testing.expectEqualStrings("POWERSHELL_TELEMETRY_OPTOUT", pty.env[0].name);
    try f.frame.queue.push("remove_package", .{ .string = "powershell" });
    try f.step();
    try testing.expect(f.frame.packages.job == null);
    try testing.expect(std.mem.find(u8, f.frame.status, "close its tab") != null);
    pty.exit = 0;
    try f.step();
    try f.frame.queue.push("remove_package", .{ .string = "powershell" });
    try waitJob(&f);
    try testing.expectEqualStrings("powershell removed", f.frame.status);
    try testing.expect(profiles.find("PowerShell") == null);
}

test "ide packages: the package_index setting is read and written" {
    var p: Packages = .init(testing.allocator);
    defer p.deinit();
    try testing.expectEqualStrings("https://github.com/riptide-editor/riptide-pkgs", p.indexAddress());
    const none = try p.write(testing.allocator);
    defer testing.allocator.free(none);
    try testing.expectEqualStrings("", none);
    try p.read("package_index: \"https://github.com/someone/fork\"\n");
    try testing.expectEqualStrings("https://github.com/someone/fork", p.indexAddress());
    const text = try p.write(testing.allocator);
    defer testing.allocator.free(text);
    var back: Packages = .init(testing.allocator);
    defer back.deinit();
    try back.read(text);
    try testing.expectEqualStrings(p.address, back.address);
}

test "ide packages: a project with no Zig server uses the installed package's, and is offered one" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const base = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const local = try Io.Dir.cwd().realPathFileAlloc(io, base, a);
    try tmp.dir.createDirPath(io, "project");
    try tmp.dir.writeFile(io, .{ .sub_path = "project/a.zig", .data = "const a = 1;\n" });
    try cache(io, tmp.dir, "0.17.1", fake_files.zls);

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    f.frame.packages.local = try Io.Dir.path.join(a, &.{ local, "local" });
    try f.frame.queue.push("open_project", .{ .string = try a.print("{s}/project", .{base}) });
    try f.step();
    try f.frame.openFile(try a.print("{s}/project/a.zig", .{base}));
    try f.step();
    try f.step();
    // none installed: the status bar says the index has one
    try testing.expect(f.frame.servers.get(.zig) == null);
    try testing.expect(std.mem.find(u8, f.frame.status, "ZLS") != null);
    // a Packages tab opened now is filtered to the language
    const tab = try view_tabs.show(&f.frame, packages_view.name);
    try f.step();
    const st = try f.frame.panel_frame.states.get(packages_view.TabState, tab.id);
    try testing.expectEqualStrings("zig", st.query_buf[0..st.query_len]);

    // the fake server of the tests, as the installed package's program
    const cwd = try std.process.currentPathAlloc(io, a);
    const fake = try Io.Dir.cwd().readFileAlloc(io, try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_lsp_exe }), a, .unlimited);
    try tmp.dir.createDirPath(io, "local/packages/zls/0.17.1");
    // with arguments after the program (#417)
    const with_args = try std.mem.replaceOwned(u8, a, fake_files.zls, "command: \"zls.exe\"", "command: \"zls.exe\"\n    arguments: { \"--enable-debug-log\" }");
    try tmp.dir.writeFile(io, .{ .sub_path = "local/packages/zls/0.17.1/package.riptide_package", .data = with_args });
    try tmp.dir.writeFile(io, .{ .sub_path = "local/packages/zls/0.17.1/zls.exe", .data = fake });
    f.frame.packages.stale = true;
    for (0..500) |_| {
        try f.step();
        if (f.frame.servers.get(.zig) != null) break;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    } else return error.TestTimedOut;
    const launch = (try f.frame.packages.serverFor(a, .zig)) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(@as(usize, 1), launch.arguments.len);
    try testing.expectEqualStrings("--enable-debug-log", launch.arguments[0]);
    const process = (f.frame.servers.get(.zig) orelse return error.TestUnexpectedResult).process;
    try testing.expectEqualStrings("--enable-debug-log", process.argv[1]);
    // stopped before the frame ends, as its program is to be deleted
    try f.frame.servers.restart();
}

test "ide packages: a project with no Zig server uses the one carried, and an installed one before it" {
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = testing.io;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const base = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const abs = try Io.Dir.cwd().realPathFileAlloc(io, base, a);
    try tmp.dir.createDirPath(io, "project");
    try tmp.dir.writeFile(io, .{ .sub_path = "project/a.zig", .data = "const a = 1;\n" });
    // the fake server of the tests, as the program of both stores
    const cwd = try std.process.currentPathAlloc(io, a);
    const fake = try Io.Dir.cwd().readFileAlloc(io, try Io.Dir.path.resolveAlloc(a, &.{ cwd, build_options.fake_lsp_exe }), a, .unlimited);
    for ([_][]const u8{ "carried", "local/packages" }) |store| {
        try tmp.dir.createDirPath(io, try a.print("{s}/zls/0.17.1", .{store}));
        try tmp.dir.writeFile(io, .{ .sub_path = try a.print("{s}/zls/0.17.1/package.riptide_package", .{store}), .data = fake_files.zls });
        try tmp.dir.writeFile(io, .{ .sub_path = try a.print("{s}/zls/0.17.1/zls.exe", .{store}), .data = fake });
    }

    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    f.frame.io = io;
    f.frame.packages.carried = try Io.Dir.path.join(a, &.{ abs, "carried" });
    f.frame.packages.stale = true;
    try f.frame.queue.push("open_project", .{ .string = try a.print("{s}/project", .{base}) });
    try f.step();
    try f.frame.openFile(try a.print("{s}/project/a.zig", .{base}));
    // none installed (no local folder): the carried one
    try waitServer(&f, "carried");
    // an installed one comes before it
    f.frame.packages.local = try Io.Dir.path.join(a, &.{ abs, "local" });
    f.frame.packages.stale = true;
    try waitServer(&f, "local\\packages");
    // stopped before the frame ends, as its program is to be deleted
    try f.frame.servers.restart();
}

/// Steps until the Zig server runs from the store whose folder is `store`.
fn waitServer(f: *Fixture, store: []const u8) !void {
    var buf: [64]u8 = undefined;
    const part = try std.fmt.bufPrint(&buf, "{s}\\zls\\0.17.1\\zls.exe", .{store});
    for (0..500) |_| {
        try f.step();
        if (f.frame.servers.get(.zig)) |s| if (std.mem.endsWith(u8, s.process.argv[0], part)) return;
        try testing.io.sleep(.fromMilliseconds(10), .awake);
    }
    return error.TestTimedOut;
}
