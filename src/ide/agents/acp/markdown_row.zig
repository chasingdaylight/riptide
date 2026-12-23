//! A line of an agent's Markdown (#524) in the Agent view: its quotes as
//! bars, its list item's mark, and its pieces in the fonts and colors of
//! their styles; and what those lines are measured with.

const std = @import("std");
const rstd = @import("rstd");
const code_colors = @import("../../code_colors.zig");
const Frame = @import("../../Frame.zig");
const markdown = @import("markdown.zig");
const ui = @import("../../../ui/__root__.zig");

const Allocator = std.mem.Allocator;
const core = ui.core;
const draw = rstd.rgl.drawlist;
const flag = core.box_flag;
const fnt = rstd.rgl.font.cache;
const Line = markdown.Line;
const Style = markdown.Style;

/// How far a quote or a list indents, in the font's size.
const indent_em = 1.75;

/// What lines are measured with: the state and the fonts of this build.
pub const Fonts = struct {
    s: *core.State,
    fr: *Frame,

    pub fn measure(self: *Fonts, max: f32) markdown.Measure {
        return .{ .ctx = self, .max = max, .indent = self.s.top(.font_size) * indent_em, .func = width };
    }

    /// Changes with what lines are measured with, but the width.
    pub fn look(self: *const Fonts) u64 {
        var h: std.hash.Wyhash = .init(0);
        const f = self.fr.fonts;
        h.update(std.mem.asBytes(&self.s.top(.font_size)));
        for ([_]?fnt.Tag{ f.main, f.code, f.strong, f.emphasis, f.strong_emphasis }) |t| h.update(std.mem.asBytes(&@as(u64, if (t) |x| @as(u64, @backingInt(x)) + 1 else 0)));
        return h.final();
    }

    pub fn colorer(self: *Fonts) markdown.Colorer {
        return .{ .ctx = self, .func = colorsOf };
    }

    fn colorsOf(ctx: *anyopaque, arena: Allocator, language: []const u8, code: []const u8) Allocator.Error![]const ui.editor.Span {
        const self: *Fonts = @ptrCast(@alignCast(ctx));
        return code_colors.ofText(arena, &self.fr.documents.queries, language, code);
    }

    fn width(ctx: ?*anyopaque, text: []const u8, style: Style, heading: u8) Allocator.Error!f32 {
        const self: *Fonts = @ptrCast(@alignCast(ctx orelse return 0));
        const cache = self.s.font_cache orelse return 0;
        const size = cache.dimFromString(fontOf(self.fr, style, heading), sizeOf(self.s, heading), 0, self.s.top(.tab_size), text) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return 0,
        };
        return size.x;
    }
};

fn fontOf(fr: *const Frame, style: Style, heading: u8) fnt.Tag {
    const f = fr.fonts;
    if (style.code) return f.code;
    const strong = style.strong or heading != 0;
    if (strong and style.emphasis) return f.strong_emphasis orelse f.strong orelse f.main;
    if (strong) return f.strong orelse f.main;
    if (style.emphasis) return f.emphasis orelse f.main;
    return f.main;
}

/// A heading's size, which stays within a row.
fn sizeOf(s: *core.State, heading: u8) f32 {
    const fs = s.top(.font_size);
    return switch (heading) {
        1 => @round(fs * 1.3),
        2 => @round(fs * 1.15),
        else => fs,
    };
}

/// Draws `line` in the row on the parent stack; `weak` for a thought's.
pub fn line(fr: *const Frame, s: *core.State, l: Line, weak: bool) core.Error!void {
    const arena = s.buildArena();
    const fs = s.top(.font_size);
    for (0..l.quotes) |_| {
        _ = try s.setNextTag("weak");
        _ = try s.setNext(.pref_width, .px(fs * indent_em, 1));
        _ = try s.buildBoxFromKey(flag.draw_side_left, .zero);
    }
    for (0..l.lists) |i| {
        if (i + 1 != l.lists or l.marker.len == 0) {
            _ = try s.spacer(.px(fs * indent_em, 1));
            continue;
        }
        _ = try s.setNext(.pref_width, .px(fs * indent_em, 1));
        _ = try s.setNext(.text_alignment, .center);
        _ = try s.setNextTag("weak");
        _ = try ui.widgets.label(s, l.marker);
    }
    if (l.kind == .rule) {
        _ = try s.setNextTag("weak");
        _ = try s.setNext(.pref_width, .pct(1, 0));
        _ = try s.setNext(.pref_height, .pct(0.5, 0));
        _ = try s.buildBoxFromKey(flag.draw_side_bottom, .zero);
        return;
    }
    if (l.pieces.len == 0) return;
    if (weak) _ = try s.pushTag("weak");
    defer if (weak) {
        _ = s.popTag();
    };
    const plain = try s.colorFromName("text");
    const link = try s.colorFromName(ui.editor.CodeColor.symbol.name());
    const quiet = quiet: {
        _ = try s.pushTag("weak");
        defer _ = s.popTag();
        break :quiet try s.colorFromName("text");
    };
    const code = try s.colorFromName(ui.editor.CodeColor.string.name());
    _ = try s.setNext(.pref_width, .pct(1, 0));
    const box = try s.buildBoxFromString(flag.draw_text, "");
    var list: draw.FStrList = .empty;
    for (l.pieces) |p| {
        const size = sizeOf(s, l.heading);
        const color = if (p.color) |c| try s.colorFromName(c.name()) else if (p.style.link) link else if (p.style.aside) quiet else if (p.style.code and l.kind == .text and !weak) code else plain;
        try list.push(arena, .{ .string = p.text, .params = .{
            .font = fontOf(fr, p.style, l.heading),
            .raster_flags = box.text_raster_flags,
            .color = color,
            .size = size,
            .underline_thickness = if (p.style.link) 1 else 0,
            .strikethrough_thickness = if (p.style.strike) 2 else 0,
        } });
    }
    try s.equipDisplayFstrs(box, &list);
}
