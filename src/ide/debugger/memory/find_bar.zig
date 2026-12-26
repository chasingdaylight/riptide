//! Find in a Memory tab (#872): a query row above the bytes that takes a
//! text, as UTF-8 or as UTF-16, hexadecimal bytes or an expression's
//! value, and what it finds selected, from the cursor on or back from it.
//! gdb's `find` and lldb's `memory find`; the reference has no such search.

const std = @import("std");
const engine = @import("../../../debug/engine/__root__.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const ui = @import("../../../ui/__root__.zig");
const keys = @import("keys.zig");
const query_bar = @import("../../query_bar.zig");
const Debugger = @import("../Debugger.zig");
const Frame = @import("../../Frame.zig");
const Offers = @import("../Offers.zig");
const Search = @import("Search.zig");

const Allocator = std.mem.Allocator;
const Range = eval.core.Range;
const core = ui.core;
const flag = core.box_flag;
const widgets = ui.widgets;
const Context = ui.panels.View.Context;

/// The most bytes looked for.
const max_needle = 1024;

/// What the row's text is.
pub const Kind = enum {
    text,
    utf16,
    bytes,
    value,

    pub fn displayName(self: Kind) []const u8 {
        return switch (self) {
            .text => "Text",
            .utf16 => "UTF-16",
            .bytes => "Bytes",
            .value => "Value",
        };
    }

    fn after(self: Kind) Kind {
        return switch (self) {
            .text => .utf16,
            .utf16 => .bytes,
            .bytes => .value,
            .value => .text,
        };
    }
};

/// A Memory tab's.
pub const State = struct {
    query: query_bar.Query = .{},
    kind: Kind = .text,
    backward: bool = false,
    /// The bytes last found.
    hit: Range = .{},
    /// Look at the next frame, for the text last looked for.
    go: bool = false,

    /// A command given in the tab: whether it is one of the search's.
    pub fn run(st: *State, command: []const u8) bool {
        const Command = enum { search, search_backwards, find_next, find_prev };
        switch (std.meta.stringToEnum(Command, command) orelse return false) {
            .search => st.open(false),
            .search_backwards => st.open(true),
            .find_next => st.again(false),
            .find_prev => st.again(true),
        }
        return true;
    }

    /// Its row opened; again, while it is typed in, the next kind.
    fn open(st: *State, backward: bool) void {
        st.backward = backward;
        const q = &st.query;
        if (q.open and !q.contents_focused) return st.choose(st.kind.after());
        q.begin(.find_in_memory, if (q.open) q.text() else q.needle());
    }

    /// The row opened where nothing was looked for yet.
    fn again(st: *State, backward: bool) void {
        if (st.query.needle().len == 0) return st.open(backward);
        st.backward = backward;
        st.go = true;
    }

    fn choose(st: *State, kind: Kind) void {
        st.kind = kind;
        st.hit = .{};
    }
};

pub const Needle = union(enum) {
    bytes: []const u8,
    /// Why it is none.
    failed: []const u8,
};

/// The bytes that `text` of `kind` names, in `a`.
pub fn needleOf(c: *eval.Ctx, a: Allocator, kind: Kind, text: []const u8) eval.core.Error!Needle {
    const cut = text[0..@min(text.len, max_needle)];
    if (cut.len == 0) return .{ .failed = "Nothing to find" };
    switch (kind) {
        .text => return .{ .bytes = cut },
        .utf16 => {
            const units = std.unicode.utf8ToUtf16LeAlloc(a, cut) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.InvalidUtf8 => return .{ .failed = "The text is not valid UTF-8" },
            };
            return .{ .bytes = std.mem.sliceAsBytes(units) };
        },
        .bytes => return if (try hexBytes(a, cut)) |b| .{ .bytes = b } else .{ .failed = "Bytes are written as hexadecimal digits, two each, such as 48 65 6c" },
        .value => {
            const e = try eval.bundles.evalFromString(c, cut);
            if (e.msgs.max_kind != .null) return .{ .failed = "The expression has no value" };
            const key = try eval.types.ops.unwrap(c, e.irtree.type_key, eval.types.ops.Unwrap.all_decorative);
            const size = eval.types.keys.byteSizeFromKey(c, key);
            if (size == 0 or size > max_needle) return .{ .failed = "The expression's value is too large to look for" };
            const out = try a.alloc(u8, @intCast(size));
            if (e.irtree.mode == .offset) {
                const at = e.value.int;
                if (!c.spaceRead(e.space, out, null, .{ .min = at, .max = at +| size })) return .{ .failed = "The expression's memory cannot be read" };
            } else {
                const v = try eval.bundles.valueEvalFromEval(c, e);
                if (size > v.value.bytes.len) return .{ .failed = "The expression's value is too large to look for" };
                @memcpy(out, v.value.bytes[0..out.len]);
            }
            return .{ .bytes = out };
        },
    }
}

/// Bytes of two hexadecimal digits each, blanks between them or not; null
/// where the text is something else.
pub fn hexBytes(a: Allocator, text: []const u8) Allocator.Error!?[]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var it = std.mem.tokenizeAny(u8, text, " \t,");
    while (it.next()) |piece| {
        const digits = if (std.ascii.startsWithIgnoreCase(piece, "0x")) piece[2..] else piece;
        if (digits.len == 1) {
            try out.append(a, std.fmt.charToDigit(digits[0], 16) catch return null);
            continue;
        }
        if (digits.len == 0 or digits.len % 2 != 0) return null;
        const bytes = try out.addManyAsSlice(a, digits.len / 2);
        _ = std.fmt.hexToBytes(bytes, digits) catch return null;
    }
    return if (out.items.len == 0) null else out.items;
}

/// What a frame of the view gave.
pub const Built = struct {
    /// The row's height.
    height: f32 = 0,
    /// The row has the keyboard.
    typing: bool = false,
    /// The bytes found, to be selected.
    found: ?Range = null,
    /// What the status bar says.
    say: ?[]const u8 = null,
};

/// The row at the top of the tab, while it is open, and what it looks for:
/// `within` from the selection `sel` of `cur` on.
pub fn build(ctx: Context, fr: *Frame, c: *eval.Ctx, st: *State, within: Range, sel: Range) core.Error!Built {
    const s = ctx.ui;
    const a = s.buildArena();
    const q = &st.query;
    const d = &fr.debugger;
    var out: Built = .{};
    var look = st.go;
    st.go = false;

    _ = try s.push(.focus_active, .on);
    const active = s.isFocusActive();
    _ = s.pop(.focus_active);
    // Escape stops the search before it closes the row
    if (active) if (d.memory_search) |j| if (j.tab == ctx.tab.id and s.slotPress(.cancel)) j.cancel();

    if (q.open and !ctx.preview) {
        out.height = s.topPxHeight();
        out.typing = active and !q.contents_focused;
        if (out.typing) fr.text_edit_mode = true;
        const width = ctx.rect.size().x;
        const kinds_w = @min(s.top(.font_size) * 20, width / 2);
        switch (try query_bar.build(s, q, .{ .min = .{ .x = 0, .y = 0 }, .max = .{ .x = width - kinds_w, .y = out.height } }, fr.fonts.main, fr.fonts.code)) {
            .none, .changed => {},
            .canceled => q.close(),
            .accepted => {
                if (!std.mem.eql(u8, q.needle(), q.text())) st.hit = .{};
                q.keepNeedle();
                look = true;
            },
        }
        if (out.typing and st.kind == .value) try d.tables.offers.field(s, c, Offers.idOf(ctx.tab.id, "find"), &q.edit, q.edit_rect);
        try kindsRow(s, st, .{ .min = .{ .x = width - kinds_w, .y = 0 }, .max = .{ .x = width, .y = out.height } });
    }

    if (look) {
        if (d.dap.session != null) {
            out.say = "Memory is not searched through a debug adapter";
            return out;
        }
        const stopped = d.stopped orelse return out;
        const eng = if (d.engine) |*e| e else return out;
        switch (try needleOf(c, a, st.kind, q.needle())) {
            .failed => |why| out.say = why,
            .bytes => |bytes| {
                // past what was found, else from the cursor itself
                const on_hit = st.hit.len() != 0 and st.hit.min == sel.min;
                d.endSearch();
                d.memory_search = Search.start(d.gpa, eng.ctrl, stopped.process, ctx.tab.id, .{
                    .needle = bytes,
                    .within = .{ .min = within.min, .max = within.max },
                    .from = if (on_hit and !st.backward) sel.min + 1 else sel.min,
                    .backward = st.backward,
                }) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => {
                        out.say = "The search could not be started";
                        return out;
                    },
                };
            },
        }
    }

    const j = d.memory_search orelse return out;
    if (j.tab != ctx.tab.id) return out;
    if (!j.finished()) {
        out.say = try a.print("Searching at 0x{x}, Escape stops", .{j.progress.at.load(.monotonic)});
        s.is_animating = true;
        return out;
    }
    const len = j.params.needle.len;
    const backward = j.params.backward;
    d.memory_search = null;
    switch (j.finish()) {
        .out_of_memory => return error.OutOfMemory,
        .not_found => out.say = "Not found",
        .canceled => out.say = "The search was stopped",
        .found => |f| {
            st.hit = .{ .min = f.vaddr, .max = f.vaddr + len };
            out.found = st.hit;
            out.say = try a.print("Found at 0x{x}{s}", .{ f.vaddr, if (!f.wrapped) "" else if (backward) ", going on from the end" else ", going on from the start" });
        },
    }
    return out;
}

/// The kinds beside the row, the one chosen marked; a press chooses.
fn kindsRow(s: *core.State, st: *State, rect: core.Bounds) core.Error!void {
    _ = try s.setNextRect(rect);
    _ = try s.setNext(.child_layout_axis, .x);
    const row = try s.buildBoxFromString(flag.draw_background | flag.draw_border, "###find_kinds");
    _ = try s.push(.parent, row);
    defer _ = s.pop(.parent);
    _ = try s.push(.pref_height, .pct(1, 0));
    defer _ = s.pop(.pref_height);
    for (std.enums.values(Kind)) |k| {
        const chosen = k == st.kind;
        _ = try s.setNextTag(if (chosen) "pop" else "weak");
        _ = try s.setNext(.pref_width, .pct(0.25, 0));
        _ = try s.setNext(.text_alignment, .center);
        const box = try s.buildBoxFromPrint(flag.clickable | flag.draw_text | flag.draw_hot_effects | (if (chosen) flag.draw_background else 0), "{s}###find_kind_{t}", .{ k.displayName(), k });
        if (s.signalFromBox(box).pressed()) {
            st.choose(k);
            st.query.contents_focused = false;
        }
    }
}
