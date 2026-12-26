//! Tests: the interface through its table alone, as the window uses it
//! (#781), without a window: made from a user's file, given a key, a frame
//! built and drawn, the questions of closing, the file written, and ended
//! with nothing left.

const std = @import("std");
const sysinfo = @import("builtin");
const rstd = @import("rstd");
const Interface = @import("../Interface.zig");
const Lasting = @import("../Lasting.zig");
const line = @import("../table.zig");
const procedures = @import("../procedures.zig");

const testing = std.testing;
const table = Interface.table;
const win32 = rstd.win32.everything;

fn wake(_: ?*anyopaque) void {}

test "gui interface: a frame, a key, the questions and the user's file through the table" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const folder = try std.Io.Dir.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    const user = try std.Io.Dir.path.join(arena, &.{ folder, "user" });
    const file = try std.Io.Dir.path.join(arena, &.{ folder, "a.zig" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "a.zig", .data = "const a = 1;\n" });
    var environ: std.process.Environ.Map = .init(testing.allocator);
    defer environ.deinit();
    var cache: rstd.rgl.font.cache.Cache = .init(testing.allocator);
    defer cache.deinit();
    var lasting: Lasting = .init(testing.allocator, testing.io, &environ, null, wake);
    defer lasting.deinit();
    const starters = lasting.starters();
    var made: line.Made = .{};
    try testing.expectEqual(line.Result.ok, table.make(&.{
        .gpa = testing.allocator,
        .io = testing.io,
        .cache = &cache,
        .environ = &environ,
        .wake = .{ .func = wake },
        .procedures = &procedures.all,
        .starters = &starters,
        .user_path = user,
        .project = null,
        .open = file,
        .profiles = &.{},
        .local_dir = null,
        .nt_symbol_path = null,
    }, &made));
    const ui = made.handle orelse return error.TestUnexpectedResult;
    defer table.end(ui);
    // any window does: nothing is drawn on it here
    const hwnd = win32.GetDesktopWindow() orelse return error.SkipZigTest;
    const in: line.FrameIn = .{ .hwnd = hwnd, .width = 1280, .height = 800, .hz = 60, .dpi = 96 };
    var out: line.FrameOut = .{};
    for (0..2) |_| try testing.expectEqual(line.Result.ok, table.frame(ui, &in, &out));
    var bucket: *const rstd.rgl.drawlist.Bucket = &.empty;
    try testing.expectEqual(line.Result.ok, table.draw(ui, .software, &bucket));
    try testing.expect(bucket != @as(*const rstd.rgl.drawlist.Bucket, &.empty));
    var next: line.Next = .{};
    table.next(ui, &next);

    // another build of the code goes on with it, with an `Io` of its own
    try testing.expectEqual(line.Result.ok, table.adopt(ui));
    try testing.expectEqual(line.Result.ok, table.frame(ui, &in, &out));
    table.next(ui, &next);

    // half of a character waits for the other
    try testing.expectEqual(line.Outcome.passed, table.message(ui, hwnd, win32.WM_NULL, 0, 0));
    try testing.expectEqual(line.Outcome.held, table.message(ui, hwnd, win32.WM_CHAR, 0xd83d, 0));
    try testing.expectEqual(line.Outcome.taken, table.message(ui, hwnd, win32.WM_CHAR, 0xde00, 0));
    try testing.expectEqual(line.Outcome.taken, table.message(ui, hwnd, win32.WM_MOUSELEAVE, 0, 0));

    // nothing is changed, so nothing is asked
    try testing.expect(table.mayClose(ui));
    var text: ?[:0]const u16 = null;
    for ([_]line.Question{ .window, .tabs }) |q| {
        try testing.expectEqual(line.Result.ok, table.ask(ui, q, &text));
        try testing.expectEqual(null, text);
    }
    var unsaved: ?[]const u8 = null;
    try testing.expectEqual(line.Result.ok, table.save(ui, &unsaved));
    try testing.expectEqual(null, unsaved);
    const written = try tmp.dir.readFileAlloc(testing.io, "user", arena, .limited(1 << 20));
    try testing.expect(written.len != 0);
}

test "gui interface: a font that cannot be read is said, with a project opened at the start (#858)" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const folder = try std.Io.Dir.path.join(arena, &.{ ".zig-cache", "tmp", &tmp.sub_path });
    const user = try std.Io.Dir.path.join(arena, &.{ folder, "user" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "user", .data = "code_font: \"No Such Font\"\n" });
    try tmp.dir.createDirPath(testing.io, "project");
    var environ: std.process.Environ.Map = .init(testing.allocator);
    defer environ.deinit();
    var cache: rstd.rgl.font.cache.Cache = .init(testing.allocator);
    defer cache.deinit();
    var lasting: Lasting = .init(testing.allocator, testing.io, &environ, null, wake);
    defer lasting.deinit();
    const starters = lasting.starters();
    var made: line.Made = .{};
    try testing.expectEqual(line.Result.ok, table.make(&.{
        .gpa = testing.allocator,
        .io = testing.io,
        .cache = &cache,
        .environ = &environ,
        .wake = .{ .func = wake },
        .procedures = &procedures.all,
        .starters = &starters,
        .user_path = user,
        .project = try std.Io.Dir.path.join(arena, &.{ folder, "project" }),
        .open = null,
        .profiles = &.{},
        .local_dir = null,
        .nt_symbol_path = null,
    }, &made));
    const ui = made.handle orelse return error.TestUnexpectedResult;
    defer table.end(ui);
    const self: *Interface = @ptrCast(@alignCast(ui));
    const hwnd = win32.GetDesktopWindow() orelse return error.SkipZigTest;
    const in: line.FrameIn = .{ .hwnd = hwnd, .width = 1280, .height = 800, .hz = 60, .dpi = 96 };
    var out: line.FrameOut = .{};
    for (0..4) |_| {
        try testing.expectEqual(line.Result.ok, table.frame(ui, &in, &out));
        var next: line.Next = .{};
        table.next(ui, &next);
    }
    try testing.expect(std.mem.startsWith(u8, self.frame.status, "The font No Such Font"));
}

test "gui interface: nothing that lasts keeps an error, whose number is each compilation's own" {
    const layout = rstd.layout;
    const nodes = try layout.reach(testing.allocator, &.{ layout.of(line.Table), layout.of(line.Start), layout.of(line.Made), layout.of(Interface) });
    defer testing.allocator.free(nodes);
    var errors: usize = 0;
    for (nodes) |n| for (n.fields) |f| {
        const t = f.type orelse continue;
        for ([_]?*const layout.Node{ t, if (t.children.len > 0) t.children[0] else null }) |held| switch ((held orelse continue).kind) {
            .error_set, .error_union, .any_error => {
                std.debug.print("the field {s}, beside {s}, keeps an error\n", .{ f.name, n.fields[0].name });
                errors += 1;
            },
            else => {},
        };
    };
    try testing.expectEqual(0, errors);
}
