//! The Packages view (`docs/design.md`, "The Packages view"): a row that
//! says what the index is and what the job does, with Refresh; a query
//! row that filters by name, title, description and language as the
//! palette matches (`rgl.drawlist.fuzzy`); a row per package, its title,
//! newest version for the machine, kind and description, the version
//! installed and whether a newer one is in the index, with Install,
//! Update and Remove; and a row per manifest that cannot be read. Rows as
//! the User Settings view's.

const std = @import("std");
const fuzzy = @import("rstd").rgl.drawlist.fuzzy;
const packages_root = @import("../packages/__root__.zig");
const packages_mod = @import("packages.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Context = ui.panels.View.Context;
const Manifest = packages_root.Manifest;
const Packages = packages_mod.Packages;
const platform = packages_root.platform;
const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;

pub const name = "packages";

pub const TabState = struct {
    scroll_pt: core.ScrollPt = .{},
    cursor: widgets.ScrollListPoint = .{ 0, 0 },
    buf: [256]u8 = undefined,
    edit: widgets.Edit = .{ .buffer = &.{} },
    query_buf: [128]u8 = undefined,
    query_len: usize = 0,
    /// Whether the query was set from the language last offered.
    seeded: bool = false,
};

const Row = union(enum) {
    status,
    query,
    /// A package, by name.
    package: []const u8,
    /// A manifest that cannot be read, by its index entry.
    bad: usize,
};

pub fn build(ctx: Context) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const pk = &fr.packages;
    if (pk.local == null) return text_view.message(ctx, "Packages need LOCALAPPDATA, which is not set.");
    pk.wanted = true;
    const st = try ctx.state(TabState);
    st.edit.buffer = &st.buf;
    const arena = s.buildArena();
    if (!st.seeded) {
        st.seeded = true;
        if (pk.suggested) |lang| {
            st.query_len = @tagName(lang).len;
            @memcpy(st.query_buf[0..st.query_len], @tagName(lang));
        }
    }
    const query = st.query_buf[0..st.query_len];

    var rows: std.ArrayList(Row) = .empty;
    try rows.appendSlice(arena, &.{ .status, .query });
    for (try names(arena, pk)) |n| if (try matches(arena, pk, n, query)) try rows.append(arena, .{ .package = n });
    for (pk.index.entries, 0..) |e, i| if (e.result == .bad) try rows.append(arena, .{ .bad = i });

    _ = try s.setNext(.focus_hot, .on);
    _ = try s.setNext(.focus_active, .on);
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.setNext(.pref_height, .pct(1, 0));
    _ = try s.setNext(.child_layout_axis, .y);
    const nav = try s.buildBoxFromString(flag.default_focus_nav_y, "###packages");
    _ = try s.push(.parent, nav);
    defer _ = s.pop(.parent);

    const fs = s.top(.font_size);
    const params: widgets.ScrollListParams = .{
        .dim_px = ctx.rect.size(),
        .row_height_px = @floor(fs * 2.4),
        .cursor_range = .{ .{}, .{} },
        .item_range = .{ .max = @intCast(rows.items.len) },
    };
    if (st.scroll_pt.settle(s.animation_info.scroll_animation_rate)) s.is_animating = true;
    if (pk.job != null) s.is_animating = true;
    const sl = try widgets.scrollListBegin(s, &params, &st.scroll_pt, &st.cursor, null);
    var pressed = false;
    var i = sl.visible_row_range.min;
    while (i < sl.visible_row_range.max) : (i += 1) {
        const out = try row(fr, s, st, ctx.tab.id, rows.items[@intCast(i)]);
        if (out.editing) fr.text_edit_mode = true;
        pressed = pressed or out.pressed;
    }
    sl.end(s);
    if (pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
}

/// The packages' names, the index's and the installed ones', each once,
/// in order.
fn names(arena: Allocator, pk: *const Packages) Allocator.Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    try out.appendSlice(arena, try pk.index.names(arena));
    for (pk.installed) |p| {
        const known = for (out.items) |n| {
            if (std.mem.eql(u8, n, p.manifest.name)) break true;
        } else false;
        if (!known) try out.append(arena, p.manifest.name);
    }
    std.mem.sort([]const u8, out.items, {}, lessThan);
    return out.items;
}

fn lessThan(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.lessThan(u8, a, b);
}

/// The manifest a row shows: the newest in the index, else the installed one's.
fn shownOf(pk: *const Packages, n: []const u8) ?*const Manifest {
    if (pk.newest(n)) |m| return m;
    if (pk.installedOf(n)) |p| return &p.manifest;
    return null;
}

fn matches(arena: Allocator, pk: *const Packages, n: []const u8, query: []const u8) Allocator.Error!bool {
    if (query.len == 0) return true;
    const m = shownOf(pk, n) orelse return (try fuzzy.find(arena, query, n)).all();
    const language = if (m.language_server) |ls| ls.language else "";
    for ([_][]const u8{ m.name, m.title, m.description, language }) |field| {
        if ((try fuzzy.find(arena, query, field)).all()) return true;
    }
    return false;
}

const Outcome = struct { editing: bool = false, pressed: bool = false };

fn row(fr: *Frame, s: *core.State, st: *TabState, tab: u64, r: Row) core.Error!Outcome {
    const arena = s.buildArena();
    const pk = &fr.packages;
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try s.rowBegin();
    defer _ = s.rowEnd();
    _ = try s.spacer(s.em(0.5, 1));
    _ = try s.push(.pref_width, .textDim(1, 1));
    defer _ = s.pop(.pref_width);
    switch (r) {
        .status => {
            const out = try button(fr, s, tab, "Refresh", "refresh_packages", "");
            _ = try s.setNext(.pref_width, .pct(1, 0));
            _ = try widgets.label(s, try statusLine(arena, pk));
            return out;
        },
        .query => {
            _ = try s.setNextTag("weak");
            _ = try widgets.label(s, "Filter");
            _ = try s.setNext(.pref_width, .pct(1, 0));
            const sig = try widgets.lineEdit(s, &st.edit, st.query_buf[0..st.query_len], "###packages_query");
            if (sig.committed()) {
                const text = st.edit.text();
                st.query_len = @min(text.len, st.query_buf.len);
                @memcpy(st.query_buf[0..st.query_len], text[0..st.query_len]);
            }
            return .{ .editing = sig.box.has(flag.clip), .pressed = sig.pressed() };
        },
        .package => |n| return packageRow(fr, s, tab, n),
        .bad => |i| {
            const e = pk.index.entries[i];
            _ = try s.setNextTag("bad");
            _ = try widgets.label(s, e.path);
            _ = try s.setNext(.pref_width, .pct(1, 0));
            _ = try widgets.label(s, switch (e.result) {
                .bad => |b| if (b.line == 0) b.message else try arena.print("line {d}: {s}", .{ b.line, b.message }),
                .ok => "",
            });
        },
    }
    return .{};
}

fn statusLine(arena: Allocator, pk: *const Packages) Allocator.Error![]const u8 {
    if (pk.job != null) {
        if (packages_mod.progress(pk)) |f| return arena.print("{s} ({d:.0}%)", .{ pk.doing.items, f * 100 });
        return pk.doing.items;
    }
    if (pk.index.entries.len == 0) return arena.print("No package index is cached; Refresh fetches it from {s}", .{pk.indexAddress()});
    const n = pk.index.entries.len;
    const k = pk.installed.len;
    return arena.print("{d} {s} in the index of {s}; {d} {s} installed", .{ n, if (n == 1) "manifest" else "manifests", pk.indexAddress(), k, if (k == 1) "package" else "packages" });
}

fn packageRow(fr: *Frame, s: *core.State, tab: u64, n: []const u8) core.Error!Outcome {
    const arena = s.buildArena();
    const pk = &fr.packages;
    const newest = pk.newest(n);
    const installed = pk.installedOf(n);
    const m = shownOf(pk, n) orelse return .{};
    // the buttons first, so that a narrow panel cuts the words off rather than them
    var out: Outcome = .{};
    var state: []const u8 = "";
    if (installed) |p| {
        const newer: ?*const Manifest = if (newest) |x| (if (x.version.order(p.manifest.version) == .gt) x else null) else null;
        out.pressed = (try button(fr, s, tab, "Remove", "remove_package", n)).pressed;
        if (newer) |x| {
            out.pressed = (try button(fr, s, tab, "Update", "update_package", n)).pressed or out.pressed;
            state = try arena.print("{s} installed; {s} is newer", .{ p.manifest.version_text, x.version_text });
        } else state = try arena.print("{s} installed", .{p.manifest.version_text});
    } else if (newest != null) {
        out = try button(fr, s, tab, "Install", "install_package", n);
    } else state = if (needsNewer(pk, n)) "needs a newer RIPTIDE" else "not for this machine";
    _ = try widgets.label(s, m.title);
    _ = try s.setNextTag("weak");
    _ = try widgets.label(s, try arena.print("{s}, {s}", .{ m.version_text, m.kindName() }));
    if (state.len != 0) {
        _ = try s.setNextTag(if (installed == null) "weak" else if (std.mem.find(u8, state, "newer") != null) "neutral" else "good");
        _ = try widgets.label(s, state);
    }
    _ = try s.setNext(.pref_width, .pct(1, 0));
    _ = try widgets.label(s, m.description);
    return out;
}

/// Whether a version of `n` for this machine is in the index for a newer
/// RIPTIDE only.
fn needsNewer(pk: *const Packages, n: []const u8) bool {
    for (pk.index.entries) |*e| switch (e.result) {
        .ok => |*m| if (std.mem.eql(u8, m.name, n) and m.download(platform.current) != null and m.riptide.order(packages_mod.riptide_version) == .gt) return true,
        .bad => {},
    };
    return false;
}

/// A button that queues `command` with `string` for the tab `tab`.
fn button(fr: *Frame, s: *core.State, tab: u64, label: []const u8, command: []const u8, string: []const u8) core.Error!Outcome {
    const arena = s.buildArena();
    _ = try s.setNext(.pref_width, s.em(8, 1));
    const sig = try widgets.button(s, try arena.print("{s}###{s}_{s}", .{ label, command, string }));
    if (sig.clicked() and fr.packages.job == null) try fr.queue.push(command, .{ .tab = tab, .string = string });
    return .{ .pressed = sig.pressed() };
}
