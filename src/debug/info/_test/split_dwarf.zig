//! Tests: the `.dwo` files of an image found where it names them or beside
//! it, and an RDI made again once one is written anew.

const std = @import("std");
const rstd = @import("rstd");
const bins = @import("rstd_test_bins");
const info = @import("../__root__.zig");
const harness = @import("harness.zig");
const split_dwarf = @import("../split_dwarf.zig");

const testing = std.testing;
const Io = std.Io;
const artifact = rstd.artifact;

test "split dwarf: a file beside the image, of this image alone" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const image = try arena.print(".zig-cache/tmp/{s}/prog.exe", .{tmp.sub_path});
    const named = (try rstd.rdi.fromdwarf.splitFiles(arena, bins.split5_image))[0];
    const moved: @TypeOf(named) = .{ .path = "C:/no/such/folder\\part.dwo", .id = named.id };
    try testing.expectEqual(null, try split_dwarf.read(arena, testing.io, image, moved, null));
    // one of another build
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "part.dwo", .data = bins.split4_dwo });
    try testing.expectEqual(null, try split_dwarf.read(arena, testing.io, image, moved, null));
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "part.dwo", .data = bins.split5_dwo });
    const got = try split_dwarf.read(arena, testing.io, image, moved, null) orelse return error.TestUnexpectedResult;
    try testing.expectEqualSlices(u8, bins.split5_dwo, got);
}

test "split dwarf: converted with the image, and again once the file is newer" {
    var h: harness.Harness = undefined;
    try h.init();
    defer h.deinit();
    const named = (try rstd.rdi.fromdwarf.splitFiles(h.arena(), bins.split5_image))[0];
    const name = Io.Dir.path.basenameWindows(named.path);
    try h.tmp.dir.writeFile(testing.io, .{ .sub_path = "prog.exe", .data = bins.split5_image });
    try h.tmp.dir.writeFile(testing.io, .{ .sub_path = name, .data = bins.split5_dwo });
    const path = try h.path("prog.exe");
    for ([_]usize{ 1, 0, 1 }, 0..) |conversions, i| {
        if (i != 0) {
            h.di.deinit();
            h.di = try h.newCache("");
        }
        if (i == 2) {
            const f = try h.tmp.dir.openFile(testing.io, name, .{ .mode = .read_write });
            defer f.close(testing.io);
            const later = try harness.mtime(try h.path("prog.exe.rdi")) + 2 * std.time.ns_per_s;
            try f.setTimestamps(testing.io, .{ .modify_timestamp = .{ .new = .fromNanoseconds(later) } });
        }
        const key = try h.di.keyFromPathTimestamp(path, try harness.mtime(path));
        try h.di.open(key);
        var access: artifact.Access = .init(testing.allocator);
        defer access.close(testing.io);
        const p = try h.load(&access, key);
        try testing.expectEqual(conversions, h.count(try h.di.takeEvents(h.arena()), .conversion_started));
        // what the image alone does not have
        const proc = rstd.rdi.lookup.procedureFromName(p, "dw_split");
        const scope = p.element(.scopes, proc.root_scope_idx);
        try testing.expect(scope.local_count != 0);
    }
}
