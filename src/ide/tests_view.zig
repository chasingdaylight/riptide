//! The Tests view (#287): what the last run of the build's test step said
//! (`project.tests`), as VibeFPMGUI's tests panel shows its tests: the
//! summary, a row for each test run with its counts and time, and one for
//! each test that failed, leaked or timed out; the selected one's message
//! below. A click on a failure's row, or Return on it, goes to its place
//! (`find_code_location`). Rows as the Problems view's.

const std = @import("std");
const project_mod = @import("../project/__root__.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Context = ui.panels.View.Context;
const core = ui.core;
const flag = core.box_flag;
const tests = project_mod.tests;

pub const name = "tests";

/// The results of the last run, in their own arena.
pub const Results = struct {
    arena: std.heap.ArenaAllocator,
    value: tests.Results = .{},
    /// Whether a run ended since the project was opened.
    ran: bool = false,

    pub fn init(gpa: Allocator) Results {
        return .{ .arena = .init(gpa) };
    }

    pub fn deinit(self: *Results) void {
        self.arena.deinit();
    }

    /// Reads the results of a run's `output`.
    pub fn take(self: *Results, output: []const u8, root: []const u8) Allocator.Error!void {
        _ = self.arena.reset(.retain_capacity);
        self.value = try tests.parse(self.arena.allocator(), output, root);
        self.ran = true;
    }
};

/// A Tests tab's scrolling and selected row.
pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: ui.widgets.ScrollListPoint = .{ 0, 0 },
};

/// The selected failure, if a failure's row is selected.
fn selectedFailure(r: *const tests.Results, cursor: i64) ?tests.Failure {
    const i = cursor - 1 - @as(i64, @intCast(r.steps.len));
    if (i < 0 or i >= r.failures.len) return null;
    return r.failures[@intCast(i)];
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const st = try ctx.state(TabState);
    const r = &fr.tests.value;
    const arena = s.buildArena();
    const fs = s.top(.font_size);
    const row_h = @floor(fs * 2.2);
    var dim = ctx.rect.size();
    const running = if (fr.projects.current) |*pr| pr.build.running() and pr.build.kind == .@"test" else false;
    _ = try s.setNext(.pref_height, .px(row_h, 1));
    _ = try s.setNext(.text_padding, fs * 0.5);
    _ = try s.setNextTag("weak");
    _ = try ui.widgets.label(s, if (running) "Running the tests" else if (!fr.tests.ran) "Run Tests (the Build menu) runs the build's test step." else if (r.summary.len == 0) "The run said nothing of its tests: see the Output view" else r.summary);
    dim.y = @max(0, dim.y - row_h);
    const n: i64 = @intCast(r.steps.len + r.failures.len);
    if (st.cursor[1] > n) st.cursor[1] = n;
    const shown = selectedFailure(r, st.cursor[1]);
    // the selected failure's message, below the rows
    const message_lines: usize = if (shown) |f| @min(12, std.mem.count(u8, f.text, "\n") + 1) else 0;
    const message_h = @as(f32, @floatFromInt(message_lines)) * row_h * 0.7;
    const params: ui.widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = .{ .x = dim.x, .y = @max(row_h, dim.y - message_h) },
        .row_height_px = row_h,
        .cursor_range = .{ .{}, .{ .min = 1, .max = n } },
        .item_range = .{ .max = n },
    };
    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    const sl = try ui.widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    _ = s.pop(.focus_active);
    var chosen: ?i64 = if (focused and st.cursor[1] >= 1 and s.slotPress(.accept)) st.cursor[1] else null;
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const sig = try row(s, r, i, i + 1 == st.cursor[1], ctx.tab.id);
        pressed = pressed or sig.pressed();
        if (sig.clicked()) chosen = i + 1;
    }
    sl.end(s);
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    if (shown) |f| try message(s, fr, f, message_lines);
    const f = selectedFailure(r, chosen orelse return) orelse return;
    const place = f.place orelse return fr.setStatus("The failure names no place in a file");
    try fr.queue.push("find_code_location", .{ .string = try arena.print("{s}:{d}:{d}", .{ place.path, place.line, place.column }) });
}

/// Row `i`: a test run's, or a failure's.
fn row(s: *core.State, r: *const tests.Results, i: i64, selected: bool, tab_id: ui.panels.Panel.Id) core.Error!core.Signal {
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
    const index: usize = @intCast(i);
    if (index < r.steps.len) {
        const st = r.steps[index];
        _ = try ui.widgets.label(s, st.name);
        _ = try s.setNextTag(if (st.failed()) "bad" else "good");
        _ = try ui.widgets.label(s, st.status);
        return s.signalFromBox(box);
    }
    const f = r.failures[index - r.steps.len];
    _ = try s.spacer(.px(fs * 1.5, 1));
    _ = try s.setNextTag("bad");
    _ = try ui.widgets.label(s, switch (f.kind) {
        .failed => "failed",
        .leaked => "leaked",
        .timed_out => "timed out",
    });
    _ = try ui.widgets.label(s, f.shortName());
    if (f.place) |place| {
        _ = try s.setNextTag("weak");
        _ = try ui.widgets.label(s, try arena.print("{s}:{d}", .{ std.Io.Dir.path.basename(place.path), place.line }));
    }
    return s.signalFromBox(box);
}

/// The first `count` lines of `f`'s message, in the code font.
fn message(s: *core.State, fr: *Frame, f: tests.Failure, count: usize) core.Error!void {
    const fs = s.top(.font_size);
    _ = try s.push(.font, fr.fonts.code);
    defer _ = s.pop(.font);
    _ = try s.push(.pref_height, .px(@floor(fs * 2.2 * 0.7), 1));
    defer _ = s.pop(.pref_height);
    _ = try s.push(.text_padding, fs * 0.5);
    defer _ = s.pop(.text_padding);
    var it = std.mem.splitScalar(u8, f.text, '\n');
    var shown: usize = 0;
    while (it.next()) |line| : (shown += 1) {
        if (shown == count) break;
        _ = try s.setNextTag("weak");
        _ = try ui.widgets.label(s, line);
    }
}
