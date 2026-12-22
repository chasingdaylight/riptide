//! A language server's log in a view, as the Output view shows the
//! build's: what the server wrote to standard error and the messages it
//! logged (`Server.log`), copied into a buffer as they come, the logs of
//! the servers of a language one after another, and shown in a read-only
//! editor that follows the text while its cursor is at the end.

const std = @import("std");
const rstd = @import("rstd");
const lsp = @import("../lsp/__root__.zig");
const project_mod = @import("../project/__root__.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Language = project_mod.Settings.Language;
const Server = lsp.Server;
const core = ui.core;
const text = rstd.text;
const Context = ui.panels.View.Context;

/// The most the buffer keeps; past it, its older half is dropped.
const max_bytes = 4 * Server.max_log;

/// A language's log as shown.
pub const Log = struct {
    buf: ?text.Buffer = null,
    /// The server the buffer follows, by its start (`Servers.startOf`),
    /// and how much of its log it holds, counting what the server dropped.
    of: u64 = 0,
    shown: u64 = 0,

    pub fn deinit(self: *Log) void {
        if (self.buf) |*b| b.deinit();
    }
};

fn append(buf: *text.Buffer, bytes: []const u8) Allocator.Error!void {
    const end = buf.len();
    buf.replace(.{ .min = end, .max = end }, bytes) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // not met: an empty range at the end is in the text
        error.RangeOutsideText, error.RangesOverlap => {},
    };
}

/// Copies into `log`'s buffer what `server`, of start `start`, logged
/// since; a server started again goes on after a line that says so.
/// Returns the buffer.
pub fn sync(gpa: Allocator, log: *Log, server: ?*const Server, start: u64) Allocator.Error!*text.Buffer {
    if (log.buf == null) log.buf = try .init(gpa);
    // zwanzig-disable-next-line optional-unwrap -- made just above
    const buf = &log.buf.?;
    const s = server orelse return buf;
    if (log.of != start) {
        if (buf.len() != 0) try append(buf, "\n---- started again ----\n\n");
        log.of = start;
        log.shown = 0;
    }
    const total = s.log_dropped + s.log.items.len;
    if (total > log.shown) {
        // what was dropped before it was shown is passed over
        const from = @max(log.shown, s.log_dropped) - s.log_dropped;
        try append(buf, s.log.items[@intCast(from)..]);
        log.shown = total;
    }
    // a buffer keeps what it ever held, so a new one takes the newer half
    if (buf.len() > max_bytes) {
        const keep = try buf.slice(gpa, .{ .min = buf.len() - max_bytes / 2, .max = buf.len() });
        defer gpa.free(keep);
        const fresh: text.Buffer = try .initText(gpa, keep);
        buf.deinit();
        buf.* = fresh;
    }
    return buf;
}

pub const TabState = struct {
    ed: ui.editor.State = .{},
    /// The buffer's version last shown.
    version: u64 = 0,
};

/// The views of the servers' logs, one per language.
pub const zig_name = "zig_server_log";
pub const c_name = "c_server_log";

pub fn buildZig(ctx: Context) core.Error!void {
    return build(ctx, .zig);
}

pub fn buildC(ctx: Context) core.Error!void {
    return build(ctx, .c);
}

fn build(ctx: Context, lang: Language) core.Error!void {
    const s = ctx.ui;
    const p = ctx.user orelse return;
    const fr: *Frame = @ptrCast(@alignCast(p));
    const st = try ctx.state(TabState);
    const buf = try sync(fr.servers.gpa, fr.servers.logs.getPtr(lang), fr.servers.get(lang), fr.servers.startOf(lang));
    if (buf.len() == 0) return text_view.message(ctx, "The language server has written nothing.");
    // the view follows the text while the cursor is at its end
    if (buf.version != st.version) {
        st.version = buf.version;
        if (buf.primarySelection().cursor == buf.len()) st.ed.contain_cursor = true;
    }
    const key = try s.buildArena().print("server_log_{d}", .{ctx.tab.id});
    const params: ui.editor.Params = .{ .font = fr.fonts.code, .font_size = s.top(.font_size), .read_only = true };
    const r = try ui.editor.build(s, buf, &st.ed, ctx.rect.size(), params, key);
    if (r.pressed) try fr.panel_frame.push(.focus_panel, .{ .panel = ctx.tab.panel.id });
}
