//! Addresses of a module without debug info named by its exports: in a
//! function it exports, in one it does not, and in a directory written
//! here; a breakpoint on an exported name.

const std = @import("std");
const rstd = @import("rstd");
const build_options = @import("build_options");
const engine = @import("../__root__.zig");
const harness = @import("harness.zig");

const testing = std.testing;
const export_names = engine.export_names;
const Harness = harness.Harness;

/// The name the exports give frame `n` of `stop`'s thread, counted from 0.
fn frameName(h: *Harness, stop: engine.Event, n: usize) !?[]const u8 {
    var access: rstd.artifact.Access = .init(testing.allocator);
    defer access.close(testing.io);
    const cs = try engine.call_stack.fromThread(h.ctrl, &access, stop.entity, true, true, h.di.nowUs() + harness.deadline_ms * 1000);
    if (n >= cs.concrete.len) return error.NoFrame;
    const rip = cs.frames[cs.concrete[n]].regs.rip;
    const module, const base = blk: {
        const store = h.ctrl.lockEntities();
        defer h.ctrl.unlockEntities();
        const p = store.fromHandle(stop.parent) orelse return error.NoProcess;
        const m = p.moduleFromVaddr(rip) orelse return error.NoModule;
        break :blk .{ m.handle, m.vaddr_range.min };
    };
    return h.ctrl.modules.exportName(h.arena(), module, rip - base);
}

test "engine: frames in a DLL without debug info are named by its exports" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const program: harness.Program = .{ .exe = build_options.exports_exe, .src = build_options.exports_src };
    const dll = try h.arena().print("\"{s}\"", .{build_options.exports_dll});
    _ = try h.push(.{ .kind = .launch, .cmd_line = &.{ program.exe, dll }, .no_window = true, .job = h.job.handle });
    const bps = [_]engine.Breakpoint{
        .{ .file_path = try h.absolute(program.src), .line = try harness.markedLine(program.src, "called_back"), .id = 1 },
        .{ .vaddr_expr = "exp_outer", .id = 2 },
    };
    // the export itself
    const at = try h.run(&bps);
    try testing.expectEqual(engine.EventCause.user_breakpoint, at.cause);
    try testing.expectEqualStrings("exp_outer", try frameName(&h, at, 0) orelse "");
    // called from it, then from the function that is not exported
    const first = try h.run(&bps);
    const outer = try frameName(&h, first, 1) orelse return error.NoName;
    try testing.expect(std.mem.startsWith(u8, outer, "exp_outer+0x"));
    const second = try h.run(&bps);
    try testing.expectEqual(null, try frameName(&h, second, 1));
    const again = try frameName(&h, second, 2) orelse return error.NoName;
    try testing.expect(std.mem.startsWith(u8, again, "exp_outer+0x"));
}

/// A directory at 0x1000 with exports at 0x2000 (`beta` and `alpha`), one
/// forwarded, one at 0x2100 by ordinal alone, and `gamma` at 0x2200.
fn directory(raw: *[256]u8) void {
    raw.* = @splat(0);
    const put = struct {
        fn put(r: *[256]u8, comptime T: type, at: usize, v: T) void {
            std.mem.writeInt(T, r[at..][0..@sizeOf(T)], v, .little);
        }
    }.put;
    put(raw, u32, 16, 1);
    put(raw, u32, 20, 5);
    put(raw, u32, 24, 4);
    put(raw, u32, 28, 0x1000 + 40);
    put(raw, u32, 32, 0x1000 + 60);
    put(raw, u32, 36, 0x1000 + 76);
    for ([_]u32{ 0x2000, 0x2000, 0x1000 + 130, 0x2100, 0x2200 }, 0..) |v, i| put(raw, u32, 40 + 4 * i, v);
    const names = [_]struct { u32, u16, []const u8 }{ .{ 90, 1, "alpha" }, .{ 100, 0, "beta" }, .{ 110, 4, "gamma" }, .{ 120, 2, "passed" } };
    for (names, 0..) |n, i| {
        put(raw, u32, 60 + 4 * i, 0x1000 + n[0]);
        put(raw, u16, 76 + 2 * i, n[1]);
        @memcpy(raw[n[0]..][0..n[2].len], n[2]);
    }
    @memcpy(raw[130..][0..11], "OTHER.other");
}

test "engine: the nearest export, not across a function that begins after it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var raw: [256]u8 = undefined;
    directory(&raw);
    const list = try export_names.fromDirectory(arena.allocator(), &raw, 0x1000);
    try testing.expectEqual(4, list.len);
    for (list) |e| try testing.expect(!std.mem.eql(u8, e.name, "passed"));

    const name = struct {
        fn name(l: []const export_names.Export, pdatas: []const u8, voff: u64) []const u8 {
            return if (export_names.nearest(l, pdatas, voff)) |e| e.name else "";
        }
    }.name;
    try testing.expectEqualStrings("", name(list, "", 0x1fff));
    try testing.expectEqualStrings("alpha", name(list, "", 0x2000));
    try testing.expectEqualStrings("alpha", name(list, "", 0x20ff));
    // the one by ordinal ends it
    try testing.expectEqualStrings("", name(list, "", 0x2110));
    try testing.expectEqualStrings("gamma", name(list, "", 0x2300));
    // functions at 0x2000, 0x2080 and 0x2200
    var pdatas: [36]u8 = @splat(0);
    for ([_]u32{ 0x2000, 0x2040, 0, 0x2080, 0x2090, 0, 0x2200, 0x2280, 0 }, 0..) |v, i| std.mem.writeInt(u32, pdatas[4 * i ..][0..4], v, .little);
    try testing.expectEqualStrings("alpha", name(list, &pdatas, 0x2050));
    try testing.expectEqualStrings("", name(list, &pdatas, 0x2084));
    try testing.expectEqualStrings("gamma", name(list, &pdatas, 0x2204));
}
