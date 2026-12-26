//! Tests: from one interface to another made from what it keeps (#787),
//! through the table alone and without a window: a text not saved goes
//! over with its undo steps; a part that the new code cannot read, a
//! question that is asked and a table that fails leave the old one as it
//! was.

const std = @import("std");
const sysinfo = @import("builtin");
const rstd = @import("rstd");
const Interface = @import("../Interface.zig");
const Lasting = @import("../Lasting.zig");
const line = @import("../table.zig");
const over_mod = @import("../over.zig");
const procedures = @import("../procedures.zig");
const Whole = @import("../../ide/saved/whole.zig").Whole;

const testing = std.testing;
const table = Interface.table;
const win32 = rstd.win32.everything;
const Part = @import("../../ide/saved/whole.zig").Part;

fn wake(_: ?*anyopaque) void {}

/// An interface with a file open, without a window.
pub const Rig = struct {
    arena: std.heap.ArenaAllocator,
    tmp: testing.TmpDir,
    environ: std.process.Environ.Map,
    cache: rstd.rgl.font.cache.Cache,
    lasting: Lasting,
    starters: line.Starters,
    start: line.Start,
    ui: *line.Handle,
    hwnd: win32.HWND,

    pub fn init(r: *Rig) !void {
        return r.initIn(null);
    }

    /// With the user's profile folder `profile`, in which sessions are kept.
    pub fn initIn(r: *Rig, profile: ?[]const u8) !void {
        r.hwnd = win32.GetDesktopWindow() orelse return error.SkipZigTest;
        r.arena = .init(testing.allocator);
        errdefer r.arena.deinit();
        const arena = r.arena.allocator();
        r.tmp = testing.tmpDir(.{});
        errdefer r.tmp.cleanup();
        const folder = try std.Io.Dir.path.join(arena, &.{ ".zig-cache", "tmp", &r.tmp.sub_path });
        try r.tmp.dir.writeFile(testing.io, .{ .sub_path = "a.zig", .data = "const a = 1;\n" });
        r.environ = .init(testing.allocator);
        errdefer r.environ.deinit();
        if (profile) |p| try r.environ.put("USERPROFILE", p);
        r.cache = .init(testing.allocator);
        errdefer r.cache.deinit();
        r.lasting = .init(testing.allocator, testing.io, &r.environ, null, wake);
        errdefer r.lasting.deinit();
        r.starters = r.lasting.starters();
        r.start = .{
            .gpa = testing.allocator,
            .io = testing.io,
            .cache = &r.cache,
            .environ = &r.environ,
            .wake = .{ .func = wake },
            .procedures = &procedures.all,
            .starters = &r.starters,
            .user_path = try std.Io.Dir.path.join(arena, &.{ folder, "user" }),
            .project = null,
            .open = try std.Io.Dir.path.join(arena, &.{ folder, "a.zig" }),
            .profiles = &.{},
            .local_dir = null,
            .nt_symbol_path = null,
        };
        var made: line.Made = .{};
        try testing.expectEqual(line.Result.ok, table.make(&r.start, &made));
        r.ui = made.handle orelse return error.TestUnexpectedResult;
        errdefer table.end(r.ui);
        // the tab made has the focus from its second frame on
        for (0..3) |_| try r.frame();
    }

    pub fn deinit(r: *Rig) void {
        table.end(r.ui);
        r.lasting.deinit();
        r.cache.deinit();
        r.environ.deinit();
        r.tmp.cleanup();
        r.arena.deinit();
    }

    pub fn frame(r: *Rig) !void {
        var out: line.FrameOut = .{};
        try testing.expectEqual(line.Result.ok, table.frame(r.ui, &.{ .hwnd = r.hwnd, .width = 1280, .height = 800, .hz = 60, .dpi = 96 }, &out));
        var next: line.Next = .{};
        table.next(r.ui, &next);
    }

    /// Types `text` where the focus is.
    pub fn typed(r: *Rig, text: []const u8) !void {
        for (text) |c| try testing.expectEqual(line.Outcome.taken, table.message(r.ui, r.hwnd, win32.WM_CHAR, c, 0));
        for (0..2) |_| try r.frame();
    }

    /// The part `name` of what is kept, in the rig's arena.
    pub fn part(r: *Rig, name: []const u8) ![]const u8 {
        var written: line.Written = .{};
        try testing.expectEqual(line.Result.ok, table.write(r.ui, &written));
        try testing.expectEqual(null, written.waits);
        for (written.whole.parts) |p| if (std.mem.eql(u8, p.name, name)) return r.arena.allocator().dupe(u8, p.text);
        return error.TestUnexpectedResult;
    }
};

/// `Interface.table`, which writes no form that `make` can read.
const spoiled: line.Table = table: {
    var t = table;
    t.write = writeSpoiled;
    break :table t;
};
var spoiled_parts: [16]Part = undefined;

fn writeSpoiled(ui: *line.Handle, out: *line.Written) callconv(.c) line.Result {
    const result = table.write(ui, out);
    const parts = out.whole.parts;
    @memcpy(spoiled_parts[0..parts.len], parts);
    for (spoiled_parts[0..parts.len]) |*p| if (std.mem.eql(u8, p.name, "texts")) {
        p.text = ".{ .list = 1 }";
    };
    out.whole.parts = spoiled_parts[0..parts.len];
    return result;
}

/// `Interface.table`, for which there is never memory.
const failing: line.Table = table: {
    var t = table;
    t.make = makeNone;
    break :table t;
};

fn makeNone(_: *const line.Start, _: *line.Made) callconv(.c) line.Result {
    return .out_of_memory;
}

/// `Interface.table`, in the middle of something.
const waiting: line.Table = table: {
    var t = table;
    t.write = writeNone;
    break :table t;
};

fn writeNone(_: *line.Handle, out: *line.Written) callconv(.c) line.Result {
    out.* = .{ .waits = "a test" };
    return .ok;
}

test "gui over: a text not saved goes over to the next interface, and only when all of it can" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    var r: Rig = undefined;
    try r.init();
    defer r.deinit();
    try r.typed("// new ");
    const texts = try r.part("texts");
    try testing.expect(std.mem.find(u8, texts, "// new") != null);

    // what cannot be read, and no memory: the old one goes on
    const old = r.ui;
    try testing.expectEqualStrings("texts", over_mod.over(&spoiled, &table, &r.start, r.ui, r.hwnd).refused);
    try testing.expectEqualStrings("", over_mod.over(&table, &failing, &r.start, r.ui, r.hwnd).refused);
    try testing.expectEqual(old, r.ui);
    try testing.expectEqualStrings(texts, try r.part("texts"));
    try r.typed("x");
    try testing.expect(!std.mem.eql(u8, texts, try r.part("texts")));

    // and then another has it all
    const before = try r.part("texts");
    r.ui = over_mod.over(&table, &table, &r.start, r.ui, r.hwnd).done;
    try testing.expectEqualStrings(before, try r.part("texts"));
    for (0..3) |_| try r.frame();
    try testing.expectEqualStrings(before, try r.part("texts"));
    // it is asked about before the window closes, as it was
    var text: ?[:0]const u16 = null;
    try testing.expectEqual(line.Result.ok, table.ask(r.ui, .window, &text));
    try testing.expect(text != null);
    try testing.expectEqualStrings("a test", over_mod.over(&waiting, &table, &r.start, r.ui, r.hwnd).waits);
    try testing.expectEqualStrings(before, try r.part("texts"));
}
