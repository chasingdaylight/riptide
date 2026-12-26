//! Tests: the session (#772) through the table: closing asks nothing where
//! it is kept, the next interface has the text not saved, and a reload
//! hands its file over, with no other window able to take it.

const std = @import("std");
const sysinfo = @import("builtin");
const Interface = @import("../Interface.zig");
const line = @import("../table.zig");
const over_mod = @import("../over.zig");
const Rig = @import("over.zig").Rig;
const Store = @import("../../ide/session/Store.zig");

const testing = std.testing;
const table = Interface.table;

fn asked(r: *Rig) !bool {
    var text: ?[:0]const u16 = null;
    try testing.expectEqual(line.Result.ok, table.ask(r.ui, .window, &text));
    return text != null;
}

/// Ends the interface as the window does, and makes another.
fn again(r: *Rig) !void {
    var unsaved: ?[]const u8 = null;
    try testing.expectEqual(line.Result.ok, table.save(r.ui, &unsaved));
    try testing.expectEqual(null, unsaved);
    table.end(r.ui);
    var made: line.Made = .{};
    try testing.expectEqual(line.Result.ok, table.make(&r.start, &made));
    r.ui = made.handle orelse return error.TestUnexpectedResult;
    for (0..3) |_| try r.frame();
}

test "gui session: closed without a question, and there again; and over a reload" {
    if (sysinfo.target.os.tag != .windows) return error.SkipZigTest;
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const here = buf[0..try std.process.currentPath(testing.io, &buf)];
    var r: Rig = undefined;
    try r.initIn(here);
    defer r.deinit();
    try r.typed("// new ");
    try testing.expect(!try asked(&r));
    try again(&r);
    try testing.expect(std.mem.find(u8, try r.part("texts"), "// new") != null);

    // the lock goes over, and is let go of at the end
    const arena = r.arena.allocator();
    const folder = (try Store.folderFor(arena, testing.io, &r.environ, r.start.user_path)) orelse return error.TestUnexpectedResult;
    r.ui = over_mod.over(&table, &table, &r.start, r.ui, r.hwnd).done;
    for (0..2) |_| try r.frame();
    try testing.expectError(error.InUse, Store.open(testing.allocator, testing.io, folder, ""));
    try r.typed("more ");
    try testing.expect(!try asked(&r));
    // the window's code ends without a question, as when Windows shuts down
    try again(&r);
    try testing.expect(std.mem.find(u8, try r.part("texts"), "more") != null);
}
