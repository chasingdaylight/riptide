//! A bench, run by `zig build bench` (with `-Doptimize=fast` for numbers
//! that mean something) and skipped otherwise: the window frame's real
//! frames at 1280 by 800 (a text tab, the palette, a menu, a form's
//! designer, the Watch view, a text of ideographs and emoji) built, painted into a draw list and drawn on
//! rgl's software surface, many times each. The median of each stage, the
//! best, median and worst draw (the best is the least disturbed by other
//! work on the machine), and a hash of each scene's pixels, are written to
//! `.zig-cache/tmp/frame-bench.txt`, each scene's last frame as a PNG
//! beside it. Then the frames as the window draws them, through
//! `rgl.drawlist.Damage`: while one small thing changes each frame (see
//! `change`), and idle, with the box around what each frame drew; the
//! last such frame must have the pixels of a full draw.

const std = @import("std");
const sysinfo = @import("builtin");
const rgl = @import("rstd").rgl;
const frame_test = @import("frame.zig");
const png = @import("../../ui/paint/_test/png.zig");
const paint = @import("../../ui/paint/__root__.zig");
const icons = @import("../../ui/icons/__root__.zig");
const core = @import("../../ui/core/__root__.zig");
const fallback_fonts = @import("../fallback_fonts.zig");
const views = @import("../debugger/watch/views.zig");
const examples_dir = @import("build_options").examples_dir;

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

pub const size: core.PointF32 = .{ .x = 1280, .y = 800 };
pub const warm_frames = 30;
pub const default_frames = 100;
pub const out_dir = ".zig-cache/tmp";

pub const Scene = enum { text, palette, menu, designer, watch, emoji };

/// One small change for frame `i` of a scene's changing frames, back and
/// forth: the caret in the text tab, the selection in the palette, the
/// hovered item of the menu, else the hovered menu of the menu bar.
pub fn change(f: *Fixture, scene: Scene, i: usize) !void {
    const there = i % 2 == 0;
    switch (scene) {
        .text, .palette, .emoji => {
            const k: core.wm.Key = switch (scene) {
                .text, .emoji => if (there) .right else .left,
                else => if (there) .down else .up,
            };
            try f.h.push(.{ .kind = .press, .key = k });
            try f.h.push(.{ .kind = .release, .key = k });
        },
        .menu => try f.h.moveMouse(100, if (there) 94 else 127),
        .designer, .watch => try f.h.moveMouse(if (there) 69 else 265, 16),
    }
}

/// The stages of a frame, in nanoseconds.
const Stage = enum { build, paint, draw, draw_no_blur };

test "frame bench: the window's frames on the software surface" {
    const gpa = testing.allocator;
    const frames = try frameCount() orelse return error.SkipZigTest;
    var report: std.Io.Writer.Allocating = .init(gpa);
    defer report.deinit();
    const w = &report.writer;
    try w.print("frame bench: {t}, {d} frames a scene at {d} by {d}, in ms\n", .{ sysinfo.mode, frames, size.x, size.y });
    try w.print("{s:<10} {s:>7} {s:>7} {s:>23} {s:>23} {s:>9} {s:>6} {s:>16}\n", .{ "", "build", "paint", "draw: best median worst", "no blur: best med worst", "instances", "blurs", "pixels" });
    for (std.enums.values(Scene)) |scene| try run(w, scene, frames);
    const dir = std.Io.Dir.cwd();
    try dir.createDirPath(testing.io, out_dir);
    try dir.writeFile(testing.io, .{ .sub_path = out_dir ++ "/frame-bench.txt", .data = report.written() });
}

/// The frames a scene draws when the bench runs (`RIPTIDE_BENCH`), else null.
pub fn frameCount() !?usize {
    const gpa = testing.allocator;
    if (!try testing.environ.containsUnempty(gpa, "RIPTIDE_BENCH")) return null;
    const s = testing.environ.getAlloc(gpa, "RIPTIDE_BENCH_FRAMES") catch return default_frames;
    defer gpa.free(s);
    return std.fmt.parseInt(usize, s, 10) catch default_frames;
}

fn run(w: *std.Io.Writer, scene: Scene, frames: usize) !void {
    const gpa = testing.allocator;
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try open(&f, scene, &tmp.sub_path);

    var surface: rgl.Surface = try .init(gpa, @intFromFloat(size.x), @intFromFloat(size.y), .{ .sw = .{} });
    defer surface.deinit(gpa);
    var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena_state.deinit();
    var times: std.EnumArray(Stage, []u64) = .initUndefined();
    for (&times.values) |*t| t.* = try gpa.alloc(u64, frames);
    defer for (times.values) |t| gpa.free(t);
    var instances: usize = 0;
    var blurs: usize = 0;

    for (0..frames) |i| {
        var t0 = now();
        try f.step();
        times.getPtr(.build).*[i] = now() - t0;
        for ([_]bool{ false, true }) |no_blur| {
            _ = arena_state.reset(.retain_capacity);
            const arena = arena_state.allocator();
            var bucket: rgl.drawlist.Bucket = .empty;
            t0 = now();
            try paint.drawUi(&f.h.state, arena, &bucket, .{ .background_blur = !no_blur });
            const painted = now();
            try rgl.drawlist.submit(arena, &surface, &bucket);
            const drawn = now();
            if (no_blur) {
                times.getPtr(.draw_no_blur).*[i] = drawn - painted;
            } else {
                times.getPtr(.paint).*[i] = painted - t0;
                times.getPtr(.draw).*[i] = drawn - painted;
                instances, blurs = count(&bucket);
            }
        }
    }
    // the last frame with blur, to look at
    _ = arena_state.reset(.retain_capacity);
    var bucket: rgl.drawlist.Bucket = .empty;
    try paint.drawUi(&f.h.state, arena_state.allocator(), &bucket, .{});
    try rgl.drawlist.submit(arena_state.allocator(), &surface, &bucket);
    var name_buf: [64]u8 = undefined;
    try png.write(arena_state.allocator(), &surface, try std.fmt.bufPrint(&name_buf, out_dir ++ "/bench-{t}.png", .{scene}));

    try w.print("{t:<10}", .{scene});
    for (&times.values) |t| std.mem.sort(u64, t, {}, std.sort.asc(u64));
    try w.print(" {d:>7.2} {d:>7.2}", .{ ms(median(times.get(.build))), ms(median(times.get(.paint))) });
    for ([_]Stage{ .draw, .draw_no_blur }) |stage| {
        const t = times.get(stage);
        try w.print("  {d:>7.2} {d:>7.2} {d:>7.2}", .{ ms(t[0]), ms(median(t)), ms(t[t.len - 1]) });
    }
    const pixels = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(surface.impl.sw.target.data));
    try w.print(" {d:>9} {d:>6} {x:0>16}\n", .{ instances, blurs, pixels });
    try runDamaged(w, &f, scene, frames, times.getPtr(.draw).*);
}

/// The frames of `f` drawn as the window draws them, each frame's whole
/// time (build, paint, draw) in `t`: while something changes, then idle.
fn runDamaged(w: *std.Io.Writer, f: *Fixture, scene: Scene, frames: usize, t: []u64) !void {
    const gpa = testing.allocator;
    var surface: rgl.Surface = try .init(gpa, @intFromFloat(size.x), @intFromFloat(size.y), .{ .sw = .{} });
    defer surface.deinit(gpa);
    var damage: rgl.drawlist.Damage = .empty;
    defer damage.deinit(gpa);
    var arena_state: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer arena_state.deinit();
    for ([_]bool{ true, false }) |changing| {
        var area: u64 = 0;
        for (0..frames + warm_frames) |i| {
            if (changing) try change(f, scene, i);
            _ = arena_state.reset(.retain_capacity);
            const arena = arena_state.allocator();
            const t0 = now();
            try f.step();
            var bucket: rgl.drawlist.Bucket = .empty;
            try paint.drawUi(&f.h.state, arena, &bucket, .{});
            const drawn = try damage.submit(gpa, arena, &surface, &bucket, .blank);
            // the first frames draw all, and idle ones settle first
            if (i < warm_frames) continue;
            t[i - warm_frames] = now() - t0;
            if (drawn) |d| area += @as(u64, d.x1 - d.x0) * (d.y1 - d.y0);
        }
        std.mem.sort(u64, t, {}, std.sort.asc(u64));
        try w.print("    {s:<9} frame: best {d:.2} median {d:.2} worst {d:.2} ms, a box of {d} pixels drawn a frame\n", .{ if (changing) "changing" else "idle", ms(t[0]), ms(median(t)), ms(t[t.len - 1]), area / frames });
    }
    // the pixels a full draw gives
    _ = arena_state.reset(.retain_capacity);
    var bucket: rgl.drawlist.Bucket = .empty;
    try paint.drawUi(&f.h.state, arena_state.allocator(), &bucket, .{});
    var full: rgl.Surface = try .init(gpa, @intFromFloat(size.x), @intFromFloat(size.y), .{ .sw = .{ .fill = .blank } });
    defer full.deinit(gpa);
    try rgl.drawlist.submit(arena_state.allocator(), &full, &bucket);
    try testing.expectEqualSlices(rgl.color.RGBA, full.impl.sw.target.data, surface.impl.sw.target.data);
}

/// Sizes `f`, a fixture made, gives it the icons, opens `scene` (`dir` a
/// folder for a project) and lets it settle.
pub fn open(f: *Fixture, scene: Scene, dir: []const u8) !void {
    f.h.size = size;
    f.frame.io = testing.io;
    const icon_font = try icons.open(&f.cache);
    f.frame.fonts.icons = icon_font;
    f.h.icon_info = icons.info(icon_font);
    try setUp(f, scene, dir);
    for (0..warm_frames) |_| try f.step();
}

/// Opens what `scene` shows; `dir` is a folder for a project.
pub fn setUp(f: *Fixture, scene: Scene, dir: []const u8) !void {
    const gpa = testing.allocator;
    for (0..3) |_| try f.step();
    switch (scene) {
        .text => {
            // a source file of some length, as a text tab
            const name = "Frame.zig";
            const body = try std.Io.Dir.cwd().readFileAlloc(testing.io, "src/ide/Frame.zig", gpa, .limited(1 << 20));
            _ = try f.frame.documents.adopt(name, body);
            try f.frame.openFile(name);
        },
        .emoji => {
            // what the fallback fonts draw, on every line
            var arena: std.heap.ArenaAllocator = .init(gpa);
            defer arena.deinit();
            try f.cache.setFallbacks((try fallback_fonts.open(arena.allocator(), &f.cache, testing.io, "", &.{})).tags);
            const line = "// \u{4E00}\u{3042}\u{D55C} \u{1F600} \u{1F1EF}\u{1F1F5} \u{1F44D}\u{1F3FD} \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467} 1\u{FE0F}\u{20E3} \u{2764}\u{FE0F} \u{2764}\n";
            var body: std.ArrayList(u8) = .empty;
            for (0..60) |_| try body.appendSlice(gpa, line);
            _ = try f.frame.documents.adopt("emoji.zig", try body.toOwnedSlice(gpa));
            try f.frame.openFile("emoji.zig");
        },
        .palette => try f.key(.p, m.ctrl | m.shift),
        .menu => try f.click(.left, "File"),
        .designer => {
            var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
            const path = try std.fmt.bufPrint(&buf, "{s}/hello/hello.form.zig", .{examples_dir});
            try f.frame.queue.push("open", .{ .string = path });
        },
        .watch => {
            var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
            try f.frame.queue.push("open_project", .{ .string = try std.fmt.bufPrint(&buf, out_dir ++ "/{s}", .{dir}) });
            try f.step();
            try f.frame.queue.push(views.watch_name, .{ .panel = f.frame.tree.focused.id });
            try f.step();
            try f.step();
            for ([_][]const u8{ "1 + 2", "6 * 7", "0x40 << 2", "nothing_here" }) |expr| {
                try f.key(.down, 0);
                try f.h.push(.{ .kind = .text, .string = expr });
                try f.step();
                try f.key(.@"return", 0);
            }
        },
    }
}

/// The instances and the blur passes of `bucket`.
pub fn count(bucket: *const rgl.drawlist.Bucket) struct { usize, usize } {
    var instances: usize = 0;
    var blurs: usize = 0;
    for (bucket.passes.items.items) |pass| switch (pass) {
        .ui => |ui| for (ui.rects.items) |g| {
            instances += g.batches.count;
        },
        .blur => blurs += 1,
        .geo3d => {},
    };
    return .{ instances, blurs };
}

pub fn now() u64 {
    return @intCast(std.Io.Clock.awake.now(testing.io).nanoseconds);
}

/// The middle of `sorted`.
pub fn median(sorted: []const u64) u64 {
    return sorted[sorted.len / 2];
}

pub fn ms(ns: u64) f64 {
    return @as(f64, @floatFromInt(ns)) / 1e6;
}
