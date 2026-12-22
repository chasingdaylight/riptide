//! The Call Stack and Registers views (#251): the stopped thread's frames,
//! each with its function, its place and its address, a click or Return on
//! one selecting it and going to its line; and the registers of the frame
//! selected. After the `call_stack` and `registers` views of the RAD
//! Debugger (`src/raddbg/raddbg.mdesk`, `src/raddbg/raddbg_views.c`),
//! commit d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games
//! Tools, whose watch table they will become when the evaluator's rows
//! reach the window. Rows as the Problems view's.
// cspell:ignore rflags fsbase gsbase vaddr

const std = @import("std");
const text_view = @import("../text_view.zig");
const ui = @import("../../ui/__root__.zig");
const frames = @import("frames.zig");
const Frame = @import("../Frame.zig");

const core = ui.core;
const flag = core.box_flag;
const Context = ui.panels.View.Context;

pub const call_stack_name = "call_stack";
pub const registers_name = "registers";

/// A tab's scrolling and selected row.
pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: ui.widgets.ScrollListPoint = .{ 0, 0 },
};

/// The registers shown, in the reference's order of the general ones.
const shown = [_][]const u8{ "rip", "rsp", "rbp", "rax", "rbx", "rcx", "rdx", "rsi", "rdi", "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15", "rflags", "fsbase", "gsbase" };

fn frameOf(ctx: Context) ?*Frame {
    const p = ctx.user orelse return null;
    return @ptrCast(@alignCast(p));
}

/// The rows' list, `n` of them; the range of those in view.
fn list(ctx: Context, st: *TabState, n: usize) core.Error!ui.widgets.ScrollList {
    const s = ctx.ui;
    const count: i64 = @intCast(n);
    const params: ui.widgets.ScrollListParams = .{
        .flags = .{ .nav = true, .snap = true },
        .dim_px = ctx.rect.size(),
        .row_height_px = @floor(s.top(.font_size) * 2.2),
        .cursor_range = .{ .{}, .{ .min = 1, .max = count } },
        .item_range = .{ .max = count },
    };
    if (st.cursor[1] > count) st.cursor[1] = count;
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    return ui.widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
}

/// A row's box, keyed by `kind`, the tab and `i`, pushed as parent.
fn rowBegin(s: *core.State, selected: bool, kind: []const u8, tab_id: ui.panels.Panel.Id, i: i64) core.Error!*core.Box {
    if (selected) _ = try s.setNextTag("pop");
    _ = try s.setNext(.child_layout_axis, .x);
    const background = if (selected) flag.draw_background else 0;
    const box = try s.buildBoxFromPrint(flag.clickable | flag.draw_hot_effects | background, "##{s}_{d}_{d}", .{ kind, tab_id, i });
    _ = try s.push(.parent, box);
    _ = try s.push(.text_padding, s.top(.font_size) * 0.5);
    return box;
}

fn rowEnd(s: *core.State) void {
    _ = s.pop(.text_padding);
    _ = s.pop(.parent);
}

/// A cell `ems` wide, or as wide as its text for 0.
fn cell(s: *core.State, ems: f32, tag: ?[]const u8, string: []const u8) core.Error!void {
    _ = try s.setNext(.pref_width, if (ems == 0) .textDim(1, 1) else s.em(ems, 1));
    if (tag) |t| _ = try s.setNextTag(t);
    _ = try ui.widgets.label(s, string);
}

pub fn buildCallStack(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const fr = frameOf(ctx) orelse return;
    const stack = &fr.debugger.stack;
    if (stack.rows.len == 0) {
        if (!stack.done) s.is_animating = true;
        return text_view.message(ctx, if (fr.debugger.stopped == null) "Nothing is stopped." else "Finding the call stack.");
    }
    const st = try ctx.state(TabState);
    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    const sl = try list(ctx, st, stack.rows.len);
    _ = s.pop(.focus_active);
    var chosen: ?usize = if (focused and st.cursor[1] >= 1 and s.slotPress(.accept)) @intCast(st.cursor[1] - 1) else null;
    var pressed = false;
    const arena = s.buildArena();
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const index: usize = @intCast(i);
        const r = stack.rows[index];
        const box = try rowBegin(s, index == stack.selected, "frame", ctx.tab.id, i);
        try cell(s, 1.5, "weak", if (index == stack.selected) "\u{25BA}" else "");
        const name = if (r.place.procedure.len != 0) r.place.procedure else "???";
        try cell(s, 16, if (r.inline_depth != 0) "weak" else null, if (r.inline_depth != 0) try arena.print("{s} [inlined]", .{name}) else name);
        try cell(s, 11, "weak", try arena.print("0x{x}", .{r.vaddr}));
        const where = if (r.place.line != 0) try arena.print("{s}:{d}", .{ std.Io.Dir.path.basename(r.place.file), r.place.line }) else r.place.module;
        try cell(s, 0, "weak", where);
        rowEnd(s);
        const sig = s.signalFromBox(box);
        pressed = pressed or sig.pressed();
        if (sig.clicked()) chosen = index;
    }
    sl.end(s);
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    const c = chosen orelse return;
    try select(fr, arena, c);
}

/// Selects frame `i`, going to its line where it has one.
pub fn select(fr: *Frame, arena: std.mem.Allocator, i: usize) core.Error!void {
    const stack = &fr.debugger.stack;
    if (i >= stack.rows.len) return;
    stack.selected = i;
    const p = stack.rows[i].place;
    if (p.line == 0) return;
    try fr.queue.push("find_code_location", .{ .string = try arena.print("{s}:{d}:1", .{ p.file, p.line }) });
}

pub fn buildRegisters(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const fr = frameOf(ctx) orelse return;
    const r = fr.debugger.stack.selectedRow() orelse {
        if (!fr.debugger.stack.done) s.is_animating = true;
        return text_view.message(ctx, "Nothing is stopped.");
    };
    const st = try ctx.state(TabState);
    _ = try s.push(.focus_active, .on);
    const sl = try list(ctx, st, shown.len);
    _ = s.pop(.focus_active);
    const arena = s.buildArena();
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const index: usize = @intCast(i);
        _ = try rowBegin(s, i + 1 == st.cursor[1], "register", ctx.tab.id, i);
        try cell(s, 6, null, shown[index]);
        try cell(s, 0, "weak", try arena.print("0x{x:0>16}", .{value(&r.regs, shown[index])}));
        rowEnd(s);
    }
    sl.end(s);
}

/// The register `name` of `regs`.
pub fn value(regs: *const frames.RegBlock, name: []const u8) u64 {
    inline for (shown) |n| if (std.mem.eql(u8, name, n)) return @field(regs, n);
    return 0;
}
