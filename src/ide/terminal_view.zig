//! The Terminal view (#297): a shell (the profile the tab's expression
//! names, or its command line, or the default profile's; #382) in the
//! project's folder on a pseudo console, its screen drawn as a grid of
//! cells in the code font, with its colors; the keys go to the shell while
//! the tab has the focus (`terminal/input.zig`), pasting writes the
//! clipboard's text to it, the mouse selects text (`terminal/select.zig`),
//! which Ctrl+Shift+C (or Ctrl+C) copies, a line that wrapped as one, and
//! the wheel scrolls through the lines above the screen, which stay in
//! view as more come; a program that asks for the mouse is told of it
//! instead (`terminal/report.zig`). Ctrl and a click follows a link the
//! program wrote (`OSC 8`). The cursor takes the shape the program
//! asks for, and blinks if it asks. Return starts a shell that ended
//! again. New Terminal opens a tab of a profile, from their list; New
//! Agent Terminal one of a profile that runs a coding agent (#457), which
//! the tab keeps, so that what goes to an agent finds its tab.
//! The same view shows a command an ACP agent ran (#534), under a name of
//! its own (`agents/acp/terminals.zig`), which starts nothing itself.

const std = @import("std");
const rstd = @import("rstd");
const agents_mod = @import("agents/__root__.zig");
const input = @import("terminal/input.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");
const Pty = @import("terminal/Pty.zig");
const Terminals = @import("terminal/Terminals.zig");
const RowDraw = @import("terminal/RowDraw.zig");
const report = @import("terminal/report.zig");
const select = @import("terminal/select.zig");
const terminal_panel = @import("terminal_panel.zig");
const split = @import("../project/CompileCommands.zig").split;

const Allocator = std.mem.Allocator;
const Tab = ui.panels.Tab;
const core = ui.core;
const flag = core.box_flag;
const vt = rstd.vt;
const Context = ui.panels.View.Context;
const Spec = ui.commands.Spec;

pub const name = "terminal";

/// The view of a command an ACP agent ran.
pub const command_name = "agent_command";

/// The lister's tag for the profiles.
pub const profiles_tag = "terminal_profiles";

/// The lister's tag for the agents' profiles.
pub const agents_tag = "agent_profiles";

pub const specs = [_]Spec{
    .{ .name = "new_terminal", .display_name = "New Terminal", .icon = .terminal, .description = "Opens a terminal of a profile: a shell's command line, named.", .search_tags = "terminal,shell,profile,console" },
    .{ .name = "restart_terminal", .display_name = "Restart Terminal", .description = "Starts the shell of the terminal again, if it ended.", .search_tags = "terminal,shell,restart" },
    .{ .name = "new_agent_terminal", .display_name = "New Agent Terminal", .icon = .terminal, .description = "Opens a terminal of a coding agent's profile, in the project's folder.", .search_tags = "agent,claude,opencode,terminal,ai" },
};

/// The tab's title: its profile's name, or the view's for a command line.
pub fn title(_: Allocator, tab: *const Tab, user: ?*anyopaque) Allocator.Error![]const u8 {
    const p = user orelse return "Terminal";
    const fr: *Frame = @ptrCast(@alignCast(p));
    return fr.terminals.profiles.nameOf(tab.expr) orelse "Terminal";
}

/// The title of a command's tab: the first word of its line.
pub fn commandTitle(arena: Allocator, tab: *const Tab, user: ?*anyopaque) Allocator.Error![]const u8 {
    const p = user orelse return "Agent Command";
    const fr: *Frame = @ptrCast(@alignCast(p));
    const s = fr.terminals.of(tab.id) orelse return "Agent Command";
    const argv = try split(arena, if (s.title.len != 0) s.title else s.command);
    if (argv.len == 0) return "Agent Command";
    return arena.print("Agent: {s}", .{std.Io.Dir.path.basename(argv[0])});
}

/// New Terminal: a tab of the profile `profile` in the terminals' panel
/// (`terminal_panel.zig`), or the list of profiles to choose from, opened
/// by `opener`, without one.
pub fn newTerminal(fr: *Frame, profile: []const u8, opener: core.Key) Allocator.Error!void {
    if (profile.len == 0) {
        fr.lister.openItems(profiles_tag, opener);
        fr.panel_frame.menu_bar.leave();
        return;
    }
    const panel = try terminal_panel.get(fr);
    const t = try fr.tree.openTab(panel, name);
    fr.tree.focusPanel(panel);
    try fr.tree.setTabExpr(t, profile);
}

/// New Agent Terminal: a tab of the agent's profile `profile`, or of the
/// one agent's, or the list of agents' profiles to choose from.
pub fn newAgentTerminal(fr: *Frame, profile: []const u8, opener: core.Key, arena: Allocator) Allocator.Error!void {
    const agents = try fr.terminals.profiles.agents(arena);
    if (profile.len == 0 and agents.len != 1) {
        fr.lister.openItems(agents_tag, opener);
        fr.panel_frame.menu_bar.leave();
        return;
    }
    try newTerminal(fr, if (profile.len == 0) agents[0].name else profile, opener);
}

/// The agents' profiles as the lister's items.
pub fn agentItems(fr: *Frame, arena: Allocator) Allocator.Error![]const ui.commands.Item {
    var out: std.ArrayList(ui.commands.Item) = .empty;
    for (try fr.terminals.profiles.agents(arena)) |pr| try out.append(arena, .{ .name = pr.name, .detail = pr.command, .command = "new_agent_terminal", .string = pr.name });
    return out.items;
}

/// The profiles as the lister's items, the default's detail saying so.
pub fn items(fr: *Frame, arena: Allocator) Allocator.Error![]const ui.commands.Item {
    const p = &fr.terminals.profiles;
    const default = p.default().name;
    var out: std.ArrayList(ui.commands.Item) = .empty;
    for (try p.all(arena)) |pr| {
        const detail = if (std.mem.eql(u8, pr.name, default)) try std.mem.concat(arena, u8, &.{ "default; ", pr.command }) else pr.command;
        try out.append(arena, .{ .name = pr.name, .detail = detail, .command = "new_terminal", .string = pr.name });
    }
    return out.items;
}

/// Restart Terminal, for the tab `tab`.
pub fn restart(fr: *Frame, tab: ui.panels.Panel.Id) Allocator.Error!void {
    const s = fr.terminals.of(tab) orelse return;
    try fr.terminals.restart(s);
}

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const cache = s.font_cache orelse return;
    const font = fr.fonts.code;
    const size = s.top(.font_size);
    const char_w = @max(1, try cache.columnSize(font, size));
    const line_h = @max(1, @ceil(cache.metrics(font, size).lineHeight() * 1.3));
    const pad = @floor(size * 0.5);
    const dim = ctx.rect.size();
    const grid: Pty.Size = .{
        .columns = @intFromFloat(std.math.clamp(@floor((dim.x - pad * 2) / char_w), 1, 1000)),
        .rows = @intFromFloat(std.math.clamp(@floor((dim.y - pad * 2) / line_h), 1, 1000)),
    };
    const session = fr.terminals.of(ctx.tab.id) orelse blk: {
        if (std.mem.eql(u8, ctx.tab.view, command_name)) return text_view.message(ctx, "The agent's command ran before RIPTIDE was last closed; its output is gone.");
        const opened = try fr.terminals.open(ctx.tab.id, grid, try agents_mod.launch.start(fr, s.buildArena(), ctx.tab.expr));
        if (opened.agent != null) fr.last_agent_tab = ctx.tab.id;
        break :blk opened;
    };
    if (session.failed) return text_view.message(ctx, "The shell could not be started.");
    try Terminals.resize(session, grid);
    session.hold();
    defer session.letGo();
    const screen = session.screen;

    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.pref_height, .pct(1, 0));
    _ = try s.setNext(.child_layout_axis, .y);
    const area = try s.buildBoxFromPrint(flag.clickable | flag.scroll | flag.draw_background, "##terminal_{d}", .{ctx.tab.id});
    _ = try s.push(.focus_active, .on);
    const focused = s.isFocusActive();
    _ = s.pop(.focus_active);
    const sig = s.signalFromBox(area);
    if (sig.pressed()) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
    const rows_top = area.rect.min.y + pad;
    if (select.dragScroll(session, sig, s.mouse.y, rows_top, rows_top + @as(f32, @floatFromInt(screen.rows)) * line_h, line_h, s.input.now_us)) |us| fr.redrawIn(us);
    const above = screen.history.count;
    // the program's, if it asked for the mouse
    const reporting = session.scroll == 0 and report.wanted(session, sig);
    if (sig.scroll.y != 0 and !reporting) {
        const step: i64 = @as(i64, sig.scroll.y) * 3;
        session.scroll = @intCast(std.math.clamp(@as(i64, @intCast(session.scroll)) - step, 0, @as(i64, @intCast(above))));
    }
    session.scroll = @min(session.scroll, above);
    const first = above - session.scroll;
    // room under the last line for the word that the shell ended
    var rows: [2]usize = .{ 0, screen.rows };
    if (session.exit != null) {
        rows[1] = @min(screen.rows, @as(usize, screen.cursor.row) + 1);
        if (rows[1] == screen.rows) rows[0] = 1;
    }
    // the cells of points, in the rows as they were laid out
    const grid_at: select.GridAt = .{ .origin = area.rect.min, .pad = pad, .char_w = char_w, .line_h = line_h, .first = first + rows[0], .rows = rows[1] - rows[0], .columns = screen.columns };
    // where the press was, though the mouse may have moved on in the same frame
    if (reporting) {
        const here = grid_at.cell(s.mouse);
        try report.send(session, sig, here.column, @intCast(@min(here.line -| above, screen.rows - 1)), sig.event_flags);
    } else {
        select.mouse(session, sig, grid_at.cell(s.dragStartMouse()), grid_at.cell(s.mouse));
        if (sig.f & core.signal_flag.left_clicked != 0 and sig.event_flags & core.wm.modifier.ctrl != 0) try openLink(fr, session, grid_at.cell(s.mouse), s.buildArena());
    }
    if (focused) {
        if (fr.window_focused and !fr.menu_open and !fr.lister.open) fr.terminals.keys_tab = ctx.tab.id;
        if (session.agent != null) {
            fr.terminals.agent_tab = ctx.tab.id;
            fr.last_agent_tab = ctx.tab.id;
        }
        try editEvents(s, session);
    }

    _ = try s.push(.parent, area);
    defer _ = s.pop(.parent);
    _ = try s.spacer(.px(pad, 1));
    const colors = try RowDraw.Colors.of(s);
    // the theme's, for the program's questions about the colors
    const host = colors.forScreen();
    const same = if (session.colors) |old| std.meta.eql(old, host) else false;
    if (!same) {
        session.colors = host;
        screen.setColors(host);
    }
    const arena = s.buildArena();
    const params: rstd.rgl.drawlist.FStrParams = .{ .font = font, .raster_flags = s.top(.text_raster_flags), .color = colors.fg, .size = size };
    const show_cursor = session.scroll == 0 and screen.modes.cursor_visible and session.running() and cursorOn(fr, session, focused, s.input.now_us);
    for (rows[0]..rows[1]) |r| {
        const cells = screen.line(first + r);
        const cursor: ?u16 = if (show_cursor and r == screen.cursor.row) screen.cursor.column else null;
        const d = try arena.create(RowDraw);
        d.* = .{
            .cells = try arena.dupe(vt.Cell, cells),
            .cache = cache,
            .char_w = char_w,
            .pad = pad,
            .colors = colors,
            .cursor = cursor,
            .shape = screen.modes.cursor_shape,
            .focused = focused,
            .selected = if (session.selection) |sel| sel.columnsOf(first + r, cells) else null,
        };
        _ = try s.setNext(.pref_width, .pct(1, 0));
        _ = try s.setNext(.pref_height, .px(line_h, 1));
        _ = try s.setNext(.child_layout_axis, .x);
        const row_box = try s.buildBoxFromKey(0, .zero);
        s.equipCustomDraw(row_box, RowDraw.draw, d);
        _ = try s.push(.parent, row_box);
        defer _ = s.pop(.parent);
        _ = try s.spacer(.px(pad, 1));
        // each piece in its cells (`RowDraw.pieces`)
        for (try d.pieces(arena, cache, params)) |*piece| {
            _ = try s.setNext(.pref_width, .px(@as(f32, @floatFromInt(piece.cells)) * char_w, 1));
            _ = try s.setNext(.pref_height, .px(line_h, 1));
            _ = try s.setNext(.text_padding, 0);
            const text_box = try s.buildBoxFromKey(flag.draw_text | flag.disable_text_trunc | flag.disable_id_string, .zero);
            try s.equipDisplayFstrs(text_box, &piece.fstrs);
            if (piece.marks.len > 0) {
                const marks = try arena.create(RowDraw.Marks);
                marks.* = .{ .cache = cache, .params = params, .char_w = char_w, .piece = piece };
                s.equipCustomDraw(text_box, RowDraw.Marks.draw, marks);
            }
        }
    }
    if (session.exit) |code| {
        _ = try s.setNextTag("weak");
        _ = try s.setNext(.text_padding, pad);
        _ = try ui.widgets.label(s, if (session.rerun) try arena.print("The shell ended with code {d}. Press Return to start it again.", .{code}) else try arena.print("The command ended with code {d}.", .{code}));
    }
}

/// Writes what is pasted into the terminal to its shell, and copies the
/// selection (the copy command, Ctrl+Shift+C), which it then lets go.
fn editEvents(s: *core.State, session: *Terminals.Session) core.Error!void {
    const arena = s.buildArena();
    const ef = core.event_flag;
    const m = core.wm.modifier;
    var it = s.nextEvent(null);
    while (it) |n| : (it = s.nextEvent(n)) {
        const ev = n.v;
        const copy_key = ev.kind == .press and ev.key == .c and ev.modifiers & (m.ctrl | m.shift | m.alt) == m.ctrl | m.shift;
        if (copy_key or (ev.kind == .edit and ev.flags & ef.copy != 0 and ev.flags & ef.delete == 0)) {
            if (try session.selectedText(arena)) |text| {
                s.output.clipboard_text = text;
                session.selection = null;
            }
            s.eatEvent(n);
            continue;
        }
        // as the paste command makes it (`ui.commands.controls`)
        if (ev.kind != .text or ev.flags & ef.paste == 0) continue;
        var bytes: std.ArrayList(u8) = .empty;
        try input.paste(arena, ev.string, session.screen.modes, &bytes);
        try session.send(bytes.items);
        s.eatEvent(n);
    }
}

/// Ctrl and a click on a link the program wrote (`OSC 8`) at `at`: a
/// file's opens in its tab, as the Output view's places do, and a web
/// page's in the browser; links of other kinds are not followed.
fn openLink(fr: *Frame, session: *Terminals.Session, at: vt.Selection.Point, arena: Allocator) Allocator.Error!void {
    var buf: [2048]u8 = undefined;
    const uri = session.screen.hyperlink(&buf, at.line, at.column) orelse return;
    // opening it may take its time
    session.letGo();
    defer session.hold();
    if (try rstd.lsp.types.pathFromUri(arena, uri)) |path| return fr.queue.push("find_code_location", .{ .string = path });
    const web = std.ascii.startsWithIgnoreCase(uri, "https://") or std.ascii.startsWithIgnoreCase(uri, "http://");
    if (!web) return fr.setStatus("Only links to files and web pages are followed");
    const sh = fr.shell orelse return fr.setStatus("The shell cannot be reached here");
    sh.open(arena, uri) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.InvalidUtf8, error.Failed => fr.setStatus("The link could not be opened"),
    };
}

/// Whether the cursor shows now: always, unless it blinks while its tab
/// has the keyboard, when the next frame is asked for as it changes.
fn cursorOn(fr: *Frame, session: *const Terminals.Session, focused: bool, now_us: u64) bool {
    const period: u64 = @as(u64, fr.terminals.blink_ms) * 1000;
    if (!session.screen.modes.cursor_blink or !focused or !fr.window_focused or period == 0) return true;
    const t = now_us -| session.blink_from_us;
    fr.redrawIn(period - t % period);
    return t / period % 2 == 0;
}
