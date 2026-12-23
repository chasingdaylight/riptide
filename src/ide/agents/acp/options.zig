//! An agent's options in its Agent tab (#537; "Session Config Options" and
//! "Session Modes" of the Agent Client Protocol, schema 1.39.1): its mode,
//! model and others as buttons under the heading, in the agent's order,
//! and Set Agent Option, which lists them. A click turns a boolean over,
//! and lists the choices of the others. The value shown is the agent's: it
//! changes once the agent answers.

const std = @import("std");
const rstd = @import("rstd");
const ui = @import("../../../ui/__root__.zig");
const Frame = @import("../../Frame.zig");
const Connection = @import("Connection.zig");
const commands = @import("commands.zig");
const parts = @import("view_parts.zig");

const Allocator = std.mem.Allocator;
const Item = ui.commands.Item;
const Option = rstd.acp.options.Option;
const core = ui.core;

/// The lister's tags for the options, and for the choices of the one in
/// `Agents.choosing`.
pub const options_tag = "acp_options";
pub const choices_tag = "acp_option_choices";

/// How many options a row of the view holds.
pub const per_row = 4;

/// Set Agent Option in the Agent tab `tab`: `string` empty lists the
/// options; an option's ID turns a boolean over or lists the choices; and
/// an ID, a line break and a value sets it.
pub fn run(fr: *Frame, tab: u64, string: []const u8, opener: core.Key) Allocator.Error!void {
    const t = commands.agentTab(fr, tab) orelse return;
    const c = fr.acp.connection(t.id) orelse return;
    fr.acp.last_tab = t.id;
    if (string.len == 0) return list(fr, options_tag, opener);
    const at = std.mem.findScalar(u8, string, '\n');
    const o = c.option(string[0 .. at orelse string.len]) orelse return;
    if (at) |i| return c.setOption(o, string[i + 1 ..]);
    switch (o.value) {
        .boolean => |on| try c.setOption(o, if (on) "off" else "on"),
        .select => {
            try fr.acp.choose(o.id);
            list(fr, choices_tag, opener);
        },
    }
}

fn list(fr: *Frame, tag: []const u8, opener: core.Key) void {
    fr.lister.openItems(tag, opener);
    fr.panel_frame.menu_bar.leave();
}

/// The options of the Agent tab that last had the focus, or, for
/// `choices_tag`, the choices of the option chosen, as the lister's items.
pub fn items(fr: *Frame, tag: []const u8, arena: Allocator) Allocator.Error![]const Item {
    var out: std.ArrayList(Item) = .empty;
    const c = fr.acp.connection(fr.acp.last_tab) orelse return &.{};
    if (std.mem.eql(u8, tag, options_tag)) {
        for (c.session.options) |o| try out.append(arena, .{ .name = o.name, .detail = try detail(arena, o.valueName(), o.description), .command = "set_agent_option", .string = o.id });
        return out.items;
    }
    const o = c.option(fr.acp.choosing) orelse return &.{};
    const s = switch (o.value) {
        .select => |s| s,
        .boolean => return &.{},
    };
    for (s.choices) |x| {
        const now = std.mem.eql(u8, x.value, s.current);
        const head = if (now and x.group.len != 0) try arena.print("current; {s}", .{x.group}) else if (now) "current" else x.group;
        try out.append(arena, .{ .name = x.name, .detail = try detail(arena, head, x.description), .command = "set_agent_option", .string = try arena.print("{s}\n{s}", .{ o.id, x.value }) });
    }
    return out.items;
}

fn detail(arena: Allocator, head: []const u8, description: []const u8) Allocator.Error![]const u8 {
    if (head.len == 0) return description;
    if (description.len == 0) return head;
    return arena.print("{s}; {s}", .{ head, description });
}

/// The options from `first`, as buttons; the ID of the one clicked.
pub fn buttons(s: *core.State, c: *const Connection, first: usize, tab: u64) core.Error!?[]const u8 {
    const arena = s.buildArena();
    const all = c.session.options;
    var clicked: ?[]const u8 = null;
    for (all[first..@min(all.len, first + per_row)], first..) |o, i| {
        if (i != first) _ = try s.spacer(s.em(0.5, 1));
        if (try parts.button(s, try arena.print("{s}: {s}", .{ o.name, o.valueName() }), "agent_option_set", tab, i)) clicked = try arena.dupe(u8, o.id);
    }
    return clicked;
}

test {
    _ = @import("_test/options.zig");
}
