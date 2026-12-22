//! The Tests view (#287, #336, #341): the tests the last run of the test
//! step found (`project.Build.tests`), as VibeFPMGUI's tests panel shows
//! its tests: the counts, and while a run goes on a bar of its progress
//! weighted by the tests' times in earlier runs; a row for each test
//! binary with its counts, and below it a row for each of its tests with
//! how it ended and its time; the selected test's output below. A click on
//! a test's row, or Return on it, goes to the place its output names
//! (`find_code_location`). Rows as the Problems view's. The selected row
//! is what Run Selected Test runs again, and the failed tests what Run
//! Failed Tests does (#341).

// cspell:ignore Wyhash

const std = @import("std");
const project_mod = @import("../project/__root__.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Context = ui.panels.View.Context;
const core = ui.core;
const flag = core.box_flag;
const test_results = project_mod.test_results;
const TestRun = project_mod.TestRun;
const Results = test_results.Results;

pub const name = "tests";

/// What the view keeps across runs: each test's time in the last run that
/// ran it, by its binary's name and its own, for the progress bar; and the
/// row the view last showed selected, for Run Selected Test.
pub const History = struct {
    gpa: Allocator,
    times: std.StringHashMapUnmanaged(u64) = .empty,
    /// The build's count of ended runs of the tests the times hold.
    seen: u64 = 0,
    /// The selected row, of the results of the build's run `selected_run`
    /// (`Build.runs`).
    selected: ?Row = null,
    selected_run: u64 = 0,

    pub fn init(gpa: Allocator) History {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *History) void {
        var it = self.times.keyIterator();
        while (it.next()) |k| self.gpa.free(k.*);
        self.times.deinit(self.gpa);
    }

    /// Keeps the times of `r`'s tests that ran.
    pub fn take(self: *History, r: Results) Allocator.Error!void {
        for (r.tests) |t| {
            const ns = t.ns orelse continue;
            if (t.binary >= r.binaries.len) continue;
            const key = try std.mem.concat(self.gpa, u8, &.{ r.binaries[t.binary].name, "\x00", t.name });
            const gop = self.times.getOrPut(self.gpa, key) catch |err| {
                self.gpa.free(key);
                return err;
            };
            if (gop.found_existing) self.gpa.free(key);
            gop.value_ptr.* = ns;
        }
    }

    /// How much of the run is done, from 0 to 1: the tests ended, each
    /// weighted by its time in an earlier run, or the mean of those.
    pub fn progress(self: *const History, r: Results, scratch: Allocator) Allocator.Error!f32 {
        var known: u64 = 0;
        var known_count: u64 = 0;
        const weights = try scratch.alloc(?u64, r.tests.len);
        for (r.tests, weights) |t, *w| {
            w.* = null;
            if (t.binary >= r.binaries.len) continue;
            const key = try std.mem.concat(scratch, u8, &.{ r.binaries[t.binary].name, "\x00", t.name });
            w.* = self.times.get(key);
            if (w.*) |ns| {
                known += ns;
                known_count += 1;
            }
        }
        const mean: f64 = if (known_count == 0) 1 else @max(1, @as(f64, @floatFromInt(known)) / @as(f64, @floatFromInt(known_count)));
        var done: f64 = 0;
        var total: f64 = 0;
        for (r.tests, weights) |t, w| {
            const weight = if (w) |ns| @max(1, @as(f64, @floatFromInt(ns))) else mean;
            total += weight;
            if (t.status != .not_run and t.status != .running) done += weight;
        }
        return if (total == 0) 0 else @floatCast(done / total);
    }
};

/// A Tests tab's scrolling and selected row, the selected row's test or
/// binary by name (`keyOf`), and the results (`Build.runs` and
/// `tests_seen`) and the list's height last built.
pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: ui.widgets.ScrollListPoint = .{ 0, 0 },
    key: ?u64 = null,
    results_at: [2]u64 = .{ 0, 0 },
    list_h: f32 = 0,
};

/// A row's test or binary, by its names, the same from run to run.
fn keyOf(r: Results, w: Row) u64 {
    var h: std.hash.Wyhash = .init(0);
    switch (w) {
        .binary => |b| {
            h.update("b");
            h.update(r.binaries[b].name);
        },
        .test_ => |i| {
            h.update("t");
            h.update(if (r.tests[i].binary < r.binaries.len) r.binaries[r.tests[i].binary].name else "");
            h.update("\x00");
            h.update(r.tests[i].name);
        },
    }
    return h.final();
}

pub const Row = union(enum) {
    binary: u32,
    test_: u32,
};

/// What Run Selected Test runs: the selected test, or every test of the
/// selected binary; null when no row of the results shown is selected.
pub fn selectedPick(fr: *const Frame) ?TestRun.Pick {
    const p = if (fr.projects.current) |*x| x else return null;
    if (fr.tests.selected_run != p.build.runs) return null;
    const r = p.build.tests;
    return switch (fr.tests.selected orelse return null) {
        .binary => |b| if (b < r.binaries.len and r.binaries[b].listed) .{ .binary = r.binaries[b].name } else null,
        .test_ => |i| if (i < r.tests.len and r.tests[i].binary < r.binaries.len) .{ .binary = r.binaries[r.tests[i].binary].name, .name = r.tests[i].name } else null,
    };
}

/// The tests Run Failed Tests runs: each that failed, and every test of a
/// binary that was not built or could not be run, in `arena`.
pub fn failedPicks(arena: Allocator, r: Results) Allocator.Error![]const TestRun.Pick {
    var out: std.ArrayList(TestRun.Pick) = .empty;
    for (r.binaries) |b| if (notRun(b)) try out.append(arena, .{ .binary = b.name });
    for (r.tests) |t| if (rerun(r, t)) try out.append(arena, .{ .binary = r.binaries[t.binary].name, .name = t.name });
    return out.items;
}

/// Whether Run Failed Tests has a test to run.
pub fn anyFailed(r: Results) bool {
    for (r.binaries) |b| if (notRun(b)) return true;
    for (r.tests) |t| if (rerun(r, t)) return true;
    return false;
}

/// Whether binary `b` was listed but not built or not run.
fn notRun(b: test_results.Binary) bool {
    return b.listed and (b.state == .not_built or b.state == .not_started);
}

/// Whether `t` failed and can be run again by its binary's name.
fn rerun(r: Results, t: test_results.Test) bool {
    return t.failed() and t.binary < r.binaries.len and r.binaries[t.binary].listed;
}

/// The rows: each binary, then its tests; then the tests of no binary (a
/// summary's failures).
fn rows(arena: Allocator, r: Results) Allocator.Error![]const Row {
    var out: std.ArrayList(Row) = .empty;
    try out.ensureTotalCapacity(arena, r.binaries.len + r.tests.len);
    for (r.binaries, 0..) |_, b| {
        out.appendAssumeCapacity(.{ .binary = @intCast(b) });
        for (r.tests, 0..) |t, i| if (t.binary == b) out.appendAssumeCapacity(.{ .test_ = @intCast(i) });
    }
    for (r.tests, 0..) |t, i| if (t.binary >= r.binaries.len) out.appendAssumeCapacity(.{ .test_ = @intCast(i) });
    return out.items;
}

/// The selected test, if a test's row is selected.
fn selectedTest(r: Results, list: []const Row, cursor: i64) ?test_results.Test {
    if (cursor < 1 or cursor > list.len) return null;
    return switch (list[@intCast(cursor - 1)]) {
        .binary => null,
        .test_ => |i| r.tests[i],
    };
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const st = try ctx.state(TabState);
    const arena = s.buildArena();
    const pr = if (fr.projects.current) |*x| x else null;
    const r: Results = if (pr) |x| x.build.tests else .{};
    const running = if (pr) |x| x.build.running() and (x.build.kind == .@"test" or x.build.kind == .list_tests) else false;
    const ran = if (pr) |x| x.build.tests_ended != 0 or running else false;
    const fs = s.top(.font_size);
    const row_h = @floor(fs * 2.2);
    var dim = ctx.rect.size();
    _ = try s.setNext(.pref_height, .px(row_h, 1));
    _ = try s.setNext(.text_padding, fs * 0.5);
    _ = try s.setNextTag("weak");
    const counts = try test_results.line(arena, r.counts());
    _ = try ui.widgets.label(s, if (running) try arena.print("Running the tests: {s}", .{counts}) else if (!ran) "Run Tests (the Build menu) runs the build's test step; List Tests lists its tests." else if (r.binaries.len == 0 and r.tests.len == 0) "The run found no tests: see the Output view" else counts);
    dim.y = @max(0, dim.y - row_h);
    if (running) {
        try bar(s, dim.x, try fr.tests.progress(r, arena));
        dim.y = @max(0, dim.y - fs * 0.4);
    }
    const list = try rows(arena, r);
    const n: i64 = @intCast(list.len);
    // when the results change, the selected row follows its test, and
    // waits for it while a run lists the tests again
    const results_at: [2]u64 = if (pr) |x| .{ x.build.runs, x.build.tests_seen } else .{ 0, 0 };
    const changed = !std.mem.eql(u64, &results_at, &st.results_at);
    st.results_at = results_at;
    const found = if (!changed) null else if (st.key) |k| for (list, 0..) |w, j| {
        if (keyOf(r, w) == k) break @as(i64, @intCast(j));
    } else null else null;
    const followed = if (found) |j| j + 1 != st.cursor[1] else false;
    if (found) |j| {
        st.cursor[1] = j + 1;
    } else if (changed and running and st.key != null) {
        st.cursor[1] = 0;
    } else if (st.cursor[1] > n) st.cursor[1] = n;
    const before = st.cursor[1];
    const shown = selectedTest(r, list, st.cursor[1]);
    // the selected test's output, below the rows
    const message_lines: usize = if (shown) |t| if (t.output.len == 0) 0 else @min(12, std.mem.count(u8, t.output, "\n") + 1) else 0;
    const message_h = @as(f32, @floatFromInt(message_lines)) * row_h * 0.7;
    const params: ui.widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = .{ .x = dim.x, .y = @max(row_h, dim.y - message_h) },
        .row_height_px = row_h,
        .cursor_range = .{ .{}, .{ .min = 1, .max = n } },
        .item_range = .{ .max = n },
    };
    // the cursor's row stays in sight as the output below it takes room,
    // and comes back in sight when a run lists it again
    if (params.dim_px.y != st.list_h or followed) {
        st.list_h = params.dim_px.y;
        keepInSight(&st.scroll_pt, st.cursor[1] - 1, std.math.lossyCast(i64, params.dim_px.y / row_h), n);
    }
    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try ui.widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    _ = s.pop(.focus_active);
    var chosen: ?i64 = if (focused and st.cursor[1] >= 1 and s.slotPress(.accept)) st.cursor[1] else null;
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const sig = try row(s, r, list[@intCast(i)], i, i + 1 == st.cursor[1], ctx.tab.id);
        if (sig.pressed()) {
            pressed = true;
            st.cursor[1] = i + 1;
        }
        if (sig.clicked()) chosen = i + 1;
    }
    sl.end(s);
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    const at: ?Row = if (st.cursor[1] >= 1 and st.cursor[1] <= n) list[@intCast(st.cursor[1] - 1)] else null;
    if (st.cursor[1] != before or found != null or !running) st.key = if (at) |w| keyOf(r, w) else null;
    // what Run Selected Test runs
    fr.tests.selected = at;
    fr.tests.selected_run = if (pr) |x| x.build.runs else 0;
    if (shown) |t| try message(s, fr, t, message_lines);
    const t = selectedTest(r, list, chosen orelse return) orelse return;
    if (!t.failed()) return;
    const place = t.place orelse return fr.setStatus("The test's output names no place in a file");
    try fr.queue.push("find_code_location", .{ .string = try arena.print("{s}:{d}:{d}", .{ place.path, place.line, place.column }) });
}

/// Scrolls so that item `item` of `count` is among the `in_sight` rows shown.
fn keepInSight(pt: *core.ScrollPt, item: i64, in_sight: i64, count: i64) void {
    if (item < 0 or item >= count) return;
    const shown = @max(1, in_sight);
    const want = if (item < pt.idx) item else if (item >= pt.idx + shown) item - shown + 1 else return;
    pt.targetIdx(std.math.clamp(want, 0, @max(0, count - 1)));
}

/// The bar of the run's progress, `done` of `width`.
fn bar(s: *core.State, width: f32, done: f32) core.Error!void {
    const fs = s.top(.font_size);
    _ = try s.setNext(.pref_height, .px(fs * 0.4, 1));
    _ = try s.setNext(.pref_width, .px(@max(1, width * std.math.clamp(done, 0, 1)), 1));
    _ = try s.setNextTag("pop");
    _ = try s.buildBoxFromString(flag.draw_background, "###tests_progress");
}

/// Row `i`: a binary's, or a test's.
fn row(s: *core.State, r: Results, which: Row, i: i64, selected: bool, tab_id: ui.panels.Panel.Id) core.Error!core.Signal {
    const fs = s.top(.font_size);
    const arena = s.buildArena();
    if (selected) _ = try s.setNextTag("pop");
    _ = try s.setNext(.child_layout_axis, .x);
    const box = try s.buildBoxFromPrint(flag.clickable | flag.draw_hot_effects | (if (selected) flag.draw_background else 0), "##test_{d}_{d}", .{ tab_id, i });
    _ = try s.push(.parent, box);
    defer _ = s.pop(.parent);
    _ = try s.push(.text_padding, fs * 0.25);
    defer _ = s.pop(.text_padding);
    _ = try s.push(.pref_width, .textDim(1, 1));
    defer _ = s.pop(.pref_width);
    _ = try s.spacer(.px(fs * 0.5, 1));
    switch (which) {
        .binary => |b| {
            const bin = r.binaries[b];
            const c = r.countsOf(b);
            _ = try ui.widgets.label(s, bin.name);
            const broken = bin.state == .not_built or bin.state == .not_started;
            _ = try s.setNextTag(if (c.failed() != 0 or broken) "bad" else if (c.pass != 0 and c.not_run == 0) "good" else "weak");
            _ = try ui.widgets.label(s, switch (bin.state) {
                .building => "building",
                .not_built => "not built",
                .not_started => "could not be run",
                .built => if (c.total == 0) "built" else try test_results.line(arena, c),
                .running => if (c.total == 0) "running" else try test_results.line(arena, c),
                .ran => try test_results.line(arena, c),
            });
        },
        .test_ => |ti| {
            const t = r.tests[ti];
            _ = try s.spacer(.px(fs * 1.5, 1));
            _ = try s.setNextTag(if (t.failed()) "bad" else switch (t.status) {
                .pass => "good",
                else => "weak",
            });
            _ = try ui.widgets.label(s, if (t.status == .pass and t.leaks != 0) "leaked" else if (t.status == .pass and t.log_errors != 0) "logged errors" else switch (t.status) {
                .not_run => "not run",
                .running => "running",
                .pass => "passed",
                .fail => "failed",
                .skip => "skipped",
                .crash => "crashed",
                .stopped => "stopped",
                .timeout => "timed out",
            });
            _ = try ui.widgets.label(s, t.shortName());
            if (t.ns) |ns| {
                _ = try s.setNextTag("weak");
                _ = try ui.widgets.label(s, try duration(arena, ns));
            }
            if (t.place) |place| if (t.failed()) {
                _ = try s.setNextTag("weak");
                _ = try ui.widgets.label(s, try arena.print("{s}:{d}", .{ std.Io.Dir.path.basename(place.path), place.line }));
            };
        },
    }
    return s.signalFromBox(box);
}

/// A time as the build writes one: `850us`, `12ms`, `2.4s`.
pub fn duration(arena: Allocator, ns: u64) Allocator.Error![]const u8 {
    if (ns < std.time.ns_per_ms) return arena.print("{d}us", .{ns / std.time.ns_per_us});
    if (ns < std.time.ns_per_s) return arena.print("{d}ms", .{ns / std.time.ns_per_ms});
    return arena.print("{d}.{d}s", .{ ns / std.time.ns_per_s, ns % std.time.ns_per_s / (std.time.ns_per_s / 10) });
}

/// The first `count` lines of `t`'s output, in the code font.
fn message(s: *core.State, fr: *Frame, t: test_results.Test, count: usize) core.Error!void {
    const fs = s.top(.font_size);
    _ = try s.push(.font, fr.fonts.code);
    defer _ = s.pop(.font);
    _ = try s.push(.pref_height, .px(@floor(fs * 2.2 * 0.7), 1));
    defer _ = s.pop(.pref_height);
    _ = try s.push(.text_padding, fs * 0.5);
    defer _ = s.pop(.text_padding);
    var it = std.mem.splitScalar(u8, t.output, '\n');
    var shown: usize = 0;
    while (it.next()) |l| : (shown += 1) {
        if (shown == count) break;
        _ = try s.setNextTag("weak");
        _ = try ui.widgets.label(s, std.mem.trimEnd(u8, l, "\r"));
    }
}
