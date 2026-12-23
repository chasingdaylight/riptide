//! The bench of `frame_bench.zig` on the GPU (#494), run by `zig build
//! bench` and skipped otherwise, and where no Vulkan device is found: each
//! scene's frames built, painted, recorded for Vulkan and drawn on a device
//! with no window (`gpu.Offscreen`, rstd N349), waiting for the device each
//! frame. The median of each stage, the best, median and worst draw, and
//! how the last frame's pixels differ from the software surface's, are
//! written to `.zig-cache/tmp/frame-bench-gpu.txt`, each scene's last frame
//! as a PNG beside it. Then the frames as the window draws them on the GPU:
//! only the box around what changed while one small thing changes each
//! frame (#506), nothing idle; timed until the frame is handed to the
//! device, which is all the window's thread waits for, and until drawn. Two tests that are not part of the bench,
//! where a device is found: each scene drawn both ways, the pixels
//! compared; and each scene's frames drawn in parts, as the window draws
//! them, against the same frames drawn whole.

const std = @import("std");
const sysinfo = @import("builtin");
const rgl = @import("rstd").rgl;
const bench = @import("frame_bench.zig");
const frame_test = @import("frame.zig");
const paint = @import("../../ui/paint/__root__.zig");

const testing = std.testing;
const gpu = rgl.vulkan.gpu;
const Fixture = frame_test.Fixture;
const Scene = bench.Scene;

const width: u32 = @intFromFloat(bench.size.x);
const height: u32 = @intFromFloat(bench.size.y);
/// The most a channel may differ from the software surface's, in 255ths:
/// rstd's shader harness allows 1 for one layer of instances, and a scene
/// blends several, each rounded.
const tolerance = 2;

const Stage = enum { build, paint, record, draw };

test "GPU frames: the bench's scenes have the software surface's pixels" {
    const gpa = testing.allocator;
    var device: gpu.Offscreen = undefined;
    device.init(gpa, "riptide-test") catch return error.SkipZigTest;
    defer device.deinit(gpa);
    for (std.enums.values(Scene)) |scene| {
        var f: Fixture = undefined;
        try f.init();
        defer f.deinit();
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        try bench.open(&f, scene, &tmp.sub_path);
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        var bucket: rgl.drawlist.Bucket = .empty;
        try paint.drawUi(&f.h.state, arena_state.allocator(), &bucket, .{});
        var surface: rgl.Surface = try .init(gpa, width, height, .{ .vulkan = .{} });
        defer surface.deinit(gpa);
        try record(arena_state.allocator(), &surface, &bucket);
        try device.draw(gpa, &surface.impl.vulkan, width, height);
        var got = try device.readback(gpa);
        defer got.deinit(gpa);
        var want = try software(gpa, arena_state.allocator(), &bucket);
        defer want.deinit(gpa);
        try testing.expectEqual(0, compare(got.data, want.impl.sw.target.data).over);
    }
}

test "GPU frames: drawn only where they changed, the bench's scenes keep their pixels" {
    const gpa = testing.allocator;
    var parts: gpu.Offscreen = undefined;
    parts.init(gpa, "riptide-test") catch return error.SkipZigTest;
    defer parts.deinit(gpa);
    var wholes: gpu.Offscreen = undefined;
    try wholes.init(gpa, "riptide-test");
    defer wholes.deinit(gpa);
    for (std.enums.values(Scene)) |scene| {
        var f: Fixture = undefined;
        try f.init();
        defer f.deinit();
        var tmp = testing.tmpDir(.{});
        defer tmp.cleanup();
        try bench.open(&f, scene, &tmp.sub_path);
        var surface: rgl.Surface = try .init(gpa, width, height, .{ .vulkan = .{} });
        defer surface.deinit(gpa);
        var damage: rgl.drawlist.Damage = .empty;
        defer damage.deinit(gpa);
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        var bucket: rgl.drawlist.Bucket = .empty;
        // the first frame draws all; each after it one small change
        var parted: usize = 0;
        for (0..5) |i| {
            if (i > 0) try bench.change(&f, scene, i);
            try f.step();
            _ = arena_state.reset(.retain_capacity);
            const arena = arena_state.allocator();
            bucket = .empty;
            try paint.drawUi(&f.h.state, arena, &bucket, .{});
            const change = try submitChanged(gpa, arena, &parts, &damage, &surface, &bucket);
            if (change != null) try parts.wait();
            if (change) |c| {
                if (c.box.x1 - c.box.x0 < width or c.box.y1 - c.box.y0 < height) parted += 1;
            }
            try wholes.draw(gpa, &surface.impl.vulkan, width, height);
            var got = try parts.readback(gpa);
            defer got.deinit(gpa);
            var want = try wholes.readback(gpa);
            defer want.deinit(gpa);
            try testing.expectEqualSlices(rgl.color.RGBA, want.data, got.data);
        }
        try testing.expect(parted > 0);
        var got = try parts.readback(gpa);
        defer got.deinit(gpa);
        var want = try software(gpa, arena_state.allocator(), &bucket);
        defer want.deinit(gpa);
        try testing.expectEqual(0, compare(got.data, want.impl.sw.target.data).over);
    }
}

test "frame bench: the window's frames on the GPU" {
    const gpa = testing.allocator;
    const frames = try bench.frameCount() orelse return error.SkipZigTest;
    var device: gpu.Offscreen = undefined;
    device.init(gpa, "riptide-bench") catch return error.SkipZigTest;
    defer device.deinit(gpa);
    var report: std.Io.Writer.Allocating = .init(gpa);
    defer report.deinit();
    const w = &report.writer;
    try w.print("frame bench on the GPU ({s}): {t}, {d} frames a scene at {d} by {d}, in ms\n", .{ device.device.name(), sysinfo.mode, frames, width, height });
    try w.print("{s:<10} {s:>7} {s:>7} {s:>7} {s:>23} {s:>9} {s:>6} {s:>16}\n", .{ "", "build", "paint", "record", "draw: best median worst", "instances", "blurs", "differ: n worst" });
    for (std.enums.values(Scene)) |scene| try run(gpa, w, &device, scene, frames);
    const dir = std.Io.Dir.cwd();
    try dir.createDirPath(testing.io, bench.out_dir);
    try dir.writeFile(testing.io, .{ .sub_path = bench.out_dir ++ "/frame-bench-gpu.txt", .data = report.written() });
}

fn run(gpa: std.mem.Allocator, w: *std.Io.Writer, device: *gpu.Offscreen, scene: Scene, frames: usize) !void {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try bench.open(&f, scene, &tmp.sub_path);

    var surface: rgl.Surface = try .init(gpa, width, height, .{ .vulkan = .{} });
    defer surface.deinit(gpa);
    var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena_state.deinit();
    var times: std.EnumArray(Stage, []u64) = .initUndefined();
    for (&times.values) |*t| t.* = try gpa.alloc(u64, frames);
    defer for (times.values) |t| gpa.free(t);
    var instances: usize = 0;
    var blurs: usize = 0;
    var bucket: rgl.drawlist.Bucket = .empty;

    for (0..frames) |i| {
        var t0 = bench.now();
        try f.step();
        var t1 = bench.now();
        times.getPtr(.build).*[i] = t1 - t0;
        _ = arena_state.reset(.retain_capacity);
        const arena = arena_state.allocator();
        bucket = .empty;
        try paint.drawUi(&f.h.state, arena, &bucket, .{});
        t0 = bench.now();
        times.getPtr(.paint).*[i] = t0 - t1;
        try record(arena, &surface, &bucket);
        t1 = bench.now();
        times.getPtr(.record).*[i] = t1 - t0;
        try device.draw(gpa, &surface.impl.vulkan, width, height);
        times.getPtr(.draw).*[i] = bench.now() - t1;
        instances, blurs = bench.count(&bucket);
    }

    // the last frame against the software surface's, and to look at
    var got = try device.readback(gpa);
    defer got.deinit(gpa);
    var want = try software(gpa, arena_state.allocator(), &bucket);
    defer want.deinit(gpa);
    const differ = compare(got.data, want.impl.sw.target.data);
    const png_bytes = try rgl.codecs.png.encode(gpa, &got);
    defer gpa.free(png_bytes);
    var name_buf: [64]u8 = undefined;
    try std.Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = try std.fmt.bufPrint(&name_buf, bench.out_dir ++ "/bench-gpu-{t}.png", .{scene}), .data = png_bytes });

    try w.print("{t:<10}", .{scene});
    for (&times.values) |t| std.mem.sort(u64, t, {}, std.sort.asc(u64));
    try w.print(" {d:>7.2} {d:>7.2} {d:>7.2}", .{ bench.ms(bench.median(times.get(.build))), bench.ms(bench.median(times.get(.paint))), bench.ms(bench.median(times.get(.record))) });
    const t = times.get(.draw);
    try w.print("  {d:>7.2} {d:>7.2} {d:>7.2}", .{ bench.ms(t[0]), bench.ms(bench.median(t)), bench.ms(t[t.len - 1]) });
    try w.print(" {d:>9} {d:>6} {d:>9} {d:>3}\n", .{ instances, blurs, differ.over, differ.worst });
    try runDamaged(gpa, w, device, &f, scene, frames, times.getPtr(.draw).*, times.getPtr(.record).*);
}

/// The frames of `f` drawn as the window draws them on the GPU, each
/// frame's whole time (build, paint, and record and draw when something
/// changed) in `t`, and up to the frame handed to the device in `handed`:
/// while something changes, then idle; then how the last frame differs from
/// the software surface's.
fn runDamaged(gpa: std.mem.Allocator, w: *std.Io.Writer, device: *gpu.Offscreen, f: *Fixture, scene: Scene, frames: usize, t: []u64, handed: []u64) !void {
    var surface: rgl.Surface = try .init(gpa, width, height, .{ .vulkan = .{} });
    defer surface.deinit(gpa);
    var damage: rgl.drawlist.Damage = .empty;
    defer damage.deinit(gpa);
    var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena_state.deinit();
    var bucket: rgl.drawlist.Bucket = .empty;
    for ([_]bool{ true, false }) |changing| {
        var drawn: usize = 0;
        var area: u64 = 0;
        for (0..frames + bench.warm_frames) |i| {
            if (changing) try bench.change(f, scene, i);
            _ = arena_state.reset(.retain_capacity);
            const arena = arena_state.allocator();
            const t0 = bench.now();
            try f.step();
            bucket = .empty;
            try paint.drawUi(&f.h.state, arena, &bucket, .{});
            const change = try submitChanged(gpa, arena, device, &damage, &surface, &bucket);
            const t1 = bench.now();
            if (change != null) try device.wait();
            // the first frames draw all, and idle ones settle first
            if (i < bench.warm_frames) continue;
            t[i - bench.warm_frames] = bench.now() - t0;
            handed[i - bench.warm_frames] = t1 - t0;
            if (change) |c| {
                drawn += 1;
                area += @as(u64, c.box.x1 - c.box.x0) * (c.box.y1 - c.box.y0);
            }
        }
        std.mem.sort(u64, t, {}, std.sort.asc(u64));
        std.mem.sort(u64, handed, {}, std.sort.asc(u64));
        try w.print("    {s:<9} frame: best {d:.2} median {d:.2} worst {d:.2} ms, handed over best {d:.2} middle {d:.2}, {d} of {d} frames drawn, a box of {d} pixels a frame\n", .{ if (changing) "changing" else "idle", bench.ms(t[0]), bench.ms(bench.median(t)), bench.ms(t[t.len - 1]), bench.ms(handed[0]), bench.ms(bench.median(handed)), drawn, frames, area / frames });
    }
    var got = try device.readback(gpa);
    defer got.deinit(gpa);
    var want = try software(gpa, arena_state.allocator(), &bucket);
    defer want.deinit(gpa);
    const differ = compare(got.data, want.impl.sw.target.data);
    try w.print("    drawn in parts, the last frame differs from software: {d} pixels, by {d} at most\n", .{ differ.over, differ.worst });
}

/// `bucket` drawn on `device` as the window draws it: recorded on `surface`
/// and handed over within the box of what changed since the last one
/// `damage` saw, over the last frame; nothing when nothing changed. What
/// changed; when anything did, `device.wait` comes next.
fn submitChanged(gpa: std.mem.Allocator, arena: std.mem.Allocator, device: *gpu.Offscreen, damage: *rgl.drawlist.Damage, surface: *rgl.Surface, bucket: *const rgl.drawlist.Bucket) !?rgl.drawlist.Damage.Change {
    const change = try damage.region(gpa, arena, width, height, bucket) orelse return null;
    try record(arena, surface, bucket);
    try device.submitRegion(gpa, &surface.impl.vulkan, width, height, .{ .part = .{ .box = change.box, .again = change.again } });
    return change;
}

/// `bucket` recorded on `surface` for the device, as the window records it.
fn record(arena: std.mem.Allocator, surface: *rgl.Surface, bucket: *const rgl.drawlist.Bucket) !void {
    rgl.vulkan.clearBatches(&surface.impl.vulkan);
    rgl.render.beginFrame(surface, .blank);
    try rgl.drawlist.submit(arena, surface, bucket);
}

/// `bucket` drawn whole on the software surface, the reference.
fn software(gpa: std.mem.Allocator, arena: std.mem.Allocator, bucket: *const rgl.drawlist.Bucket) !rgl.Surface {
    var s: rgl.Surface = try .init(gpa, width, height, .{ .sw = .{ .fill = .blank } });
    errdefer s.deinit(gpa);
    try rgl.drawlist.submit(arena, &s, bucket);
    return s;
}

/// How many pixels of `got` differ from `want` by more than `tolerance` in
/// a channel, and the largest difference.
fn compare(got: []const rgl.color.RGBA, want: []const rgl.color.RGBA) struct { over: usize, worst: u8 } {
    var over: usize = 0;
    var worst: u8 = 0;
    for (got, want) |g, x| {
        const d = @max(@max(absDiff(g.r, x.r), absDiff(g.g, x.g)), @max(absDiff(g.b, x.b), absDiff(g.a, x.a)));
        worst = @max(worst, d);
        if (d > tolerance) over += 1;
    }
    return .{ .over = over, .worst = worst };
}

fn absDiff(a: u8, b: u8) u8 {
    return if (a > b) a - b else b - a;
}
