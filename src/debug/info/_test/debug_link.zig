//! Tests: an image whose DWARF is in the file its `.gnu_debuglink` names.

const std = @import("std");
const rstd = @import("rstd");
const bins = @import("rstd_test_bins");
const harness = @import("harness.zig");
const linked = @import("linked.zig");
const debug_link = @import("../debug_link.zig");

const testing = std.testing;
const artifact = rstd.artifact;

const whole = bins.dwarf5_c_image;

test "debug link: beside the image, then in .debug, with the CRC alone" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const io = testing.io;
    const path = try arena.print(".zig-cache/tmp/{s}/prog.exe", .{tmp.sub_path});
    const image = try linked.stripped(arena, whole, "prog.debug");
    try testing.expectEqual(null, try debug_link.find(arena, io, path, image));
    try testing.expectEqual(null, try debug_link.find(arena, io, path, whole));
    // one of another build
    try tmp.dir.writeFile(io, .{ .sub_path = "prog.debug", .data = bins.dwarf4_c_image });
    try testing.expectEqual(null, try debug_link.find(arena, io, path, image));
    try tmp.dir.createDirPath(io, ".debug");
    try tmp.dir.writeFile(io, .{ .sub_path = ".debug/prog.debug", .data = whole });
    var found = try debug_link.find(arena, io, path, image) orelse return error.TestUnexpectedResult;
    defer found.mapped.close(io);
    try testing.expect(std.mem.endsWith(u8, std.Io.Dir.path.dirname(found.path) orelse "", ".debug"));
    try testing.expectEqualSlices(u8, whole, found.mapped.bytes);
}

test "debug link: converted with the image, and again once the file is newer" {
    var h: harness.Harness = undefined;
    try h.init();
    defer h.deinit();
    const io = testing.io;
    try h.tmp.dir.writeFile(io, .{ .sub_path = "prog.exe", .data = try linked.stripped(h.arena(), whole, "prog.debug") });
    try h.tmp.dir.writeFile(io, .{ .sub_path = "prog.debug", .data = whole });
    const path = try h.path("prog.exe");
    for ([_]usize{ 1, 0, 1 }, 0..) |conversions, i| {
        if (i != 0) {
            h.di.deinit();
            h.di = try h.newCache("");
        }
        if (i == 2) {
            const f = try h.tmp.dir.openFile(io, "prog.debug", .{ .mode = .read_write });
            defer f.close(io);
            const later = try harness.mtime(try h.path("prog.exe.rdi")) + 2 * std.time.ns_per_s;
            try f.setTimestamps(io, .{ .modify_timestamp = .{ .new = .fromNanoseconds(later) } });
        }
        const key = try h.di.keyFromPathTimestamp(path, try harness.mtime(path));
        try h.di.open(key);
        var access: artifact.Access = .init(testing.allocator);
        defer access.close(io);
        const p = try h.load(&access, key);
        try testing.expectEqual(conversions, h.count(try h.di.takeEvents(h.arena()), .conversion_started));
        try testing.expect(p.element(.scopes, rstd.rdi.lookup.procedureFromName(p, "main").root_scope_idx).voff_range_opl != 0);
    }
}
