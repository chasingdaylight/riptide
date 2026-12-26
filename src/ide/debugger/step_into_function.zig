//! Step Into Function (#868): one of the calls of the line the thread is
//! at is chosen to step into, `h` of `f(g(), h())`, as lldb-dap answers
//! `stepInTargets` and Visual Studio's Step Into Specific does; those of a
//! line with several are listed. Through a debug adapter its own.

const std = @import("std");
const debug = @import("../../debug/__root__.zig");
const ui = @import("../../ui/__root__.zig");
const dap_link = @import("dap_link.zig");
const place = @import("place.zig");
const Frame = @import("../Frame.zig");

const Allocator = std.mem.Allocator;
const Item = ui.commands.Item;
const Spec = ui.commands.Spec;
const Status = ui.commands.Availability.Status;
const step_targets = debug.engine.step_targets;

// cspell:ignore ubsan asan chkstk
/// How the functions begin that compilers call for their checks and for the
/// stack, which no line of the program names.
const checks = [_][]const u8{ "__ubsan_", "__asan_", "__chkstk", "___chkstk", "__security_check_cookie", "_RTC_", "__stack_chk_fail", "debug.FullPanic(" };

pub const Kind = enum { step_into_function };

pub const specs = [_]Spec{
    .{ .name = "step_into_function", .display_name = "Step Into Function", .icon = .step_into, .description = "Steps into one of the calls of the line, chosen from a list where it has several.", .search_tags = "specific,target,call,thread" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The lister's tag for the calls of the line.
pub const calls_tag = "calls_of_line";

const none_left = "The line has no call left to step into";

pub fn status(fr: *const Frame, kind: Kind) Status {
    _ = kind;
    const d = &fr.debugger;
    return .{ .enabled = d.stopped != null and !d.running and !d.onDump() and (!dap_link.inUse(fr) or dap_link.can(fr, "step_in_targets")) };
}

/// Steps into the call `regs.string` says, as `items` has it, else into the
/// line's one call, or lists them.
pub fn run(fr: *Frame, kind: Kind, regs: ui.commands.Regs, arena: Allocator) Allocator.Error!void {
    _ = kind;
    const d = &fr.debugger;
    if (d.dap.session != null) {
        const said = if (regs.string.len == 0)
            try dap_link.askStepInTargets(fr)
        else if (std.fmt.parseInt(i64, regs.string, 10)) |id| try dap_link.stepInTarget(fr, id) else |_| null;
        if (said) |text| fr.setStatus(text);
        return;
    }
    if (d.onDump()) return fr.setStatus("Cannot step a thread from a dump file.");
    const s = d.stopped orelse return fr.setStatus("Must have a selected thread to step.");
    if (d.running) return fr.setStatus("Must halt before stepping into a function.");
    const e = if (d.engine) |*e| e else return;
    if (regs.string.len != 0) return into(fr, std.fmt.parseInt(u64, regs.string, 0) catch return);
    const found = try step_targets.calls(e.ctrl, arena, s.thread);
    if (!found.good_read) return fr.setStatus("The code of the line could not be read yet");
    if (!found.good_line_info) return fr.setStatus("The thread is at no source line: Step Into (Assembly) goes into a call");
    const own = try ofProgram(fr, arena, found.list);
    switch (own.len) {
        0 => fr.setStatus(none_left),
        1 => try into(fr, own[0].call.vaddr),
        else => list(fr, regs.ui_key),
    }
}

const Named = struct { call: step_targets.Call, place: place.Place = .{} };

/// `calls` with the functions they go to, but those of the compiler's own.
fn ofProgram(fr: *Frame, arena: Allocator, calls: []const step_targets.Call) Allocator.Error![]const Named {
    const d = &fr.debugger;
    const s = d.stopped orelse return &.{};
    const e = if (d.engine) |*e| e else return &.{};
    var out: std.ArrayList(Named) = .empty;
    next: for (calls) |c| {
        var n: Named = .{ .call = c };
        if (c.target != 0) switch (try place.lookupIn(e, arena, s.process, c.target, null)) {
            .found => |p| n.place = p,
            .pending, .none => {},
        };
        // Zig's, in a C program it builds, are named otherwise
        if (std.mem.endsWith(u8, n.place.file, "ubsan_rt.zig")) continue;
        for (checks) |x| if (std.mem.startsWith(u8, n.place.procedure, x)) continue :next;
        try out.append(arena, n);
    }
    return out.items;
}

fn into(fr: *Frame, vaddr: u64) Allocator.Error!void {
    fr.debugger.into_call = vaddr;
    try fr.debugger.push(.step_into_call);
}

fn list(fr: *Frame, opener: @FieldType(ui.commands.Regs, "ui_key")) void {
    fr.lister.openItems(calls_tag, opener);
    fr.panel_frame.menu_bar.leave();
}

/// Goes on once a debug adapter has said the calls asked of it.
pub fn poll(fr: *Frame) Allocator.Error!void {
    const s = fr.debugger.dap.session orelse return;
    if (!s.step_targets_new) return;
    s.step_targets_new = false;
    switch (s.step_targets.len) {
        0 => fr.setStatus(none_left),
        1 => if (try dap_link.stepInTarget(fr, s.step_targets[0].id)) |text| fr.setStatus(text),
        else => list(fr, .zero),
    }
}

/// The lister's rows for `calls_tag`, in the line's order.
pub fn items(fr: *Frame, arena: Allocator) Allocator.Error![]const Item {
    const d = &fr.debugger;
    if (d.running) return &.{};
    var out: std.ArrayList(Item) = .empty;
    if (d.dap.session) |s| {
        if (!s.isStopped()) return &.{};
        for (s.step_targets, 1..) |t, i| try out.append(arena, .{
            .name = t.label,
            .detail = try arena.print("call {d}", .{i}),
            .command = "step_into_function",
            .string = try arena.print("{d}", .{t.id}),
        });
        return out.items;
    }
    const s = d.stopped orelse return &.{};
    const e = if (d.engine) |*e| e else return &.{};
    if (d.onDump()) return &.{};
    const found = try step_targets.calls(e.ctrl, arena, s.thread);
    for (try ofProgram(fr, arena, found.list), 1..) |n, i| {
        const p = n.place;
        const where = if (p.line != 0) try arena.print(", {s}:{d}", .{ std.Io.Dir.path.basename(p.file), p.line }) else if (p.module.len != 0) try arena.print(", {s}", .{p.module}) else "";
        try out.append(arena, .{
            .name = if (p.procedure.len != 0) p.procedure else n.call.text,
            .detail = try arena.print("call {d}{s}", .{ i, where }),
            .command = "step_into_function",
            .string = try arena.print("0x{x}", .{n.call.vaddr}),
        });
    }
    return out.items;
}
