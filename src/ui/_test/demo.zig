//! Tests: the demonstration screen built in a window of 400 by 300 and
//! driven as the window drives it.

const std = @import("std");
const core = @import("../core/__root__.zig");
const dark_theme = @import("../dark_theme.zig");
const fonts = @import("../core/_test/fonts.zig");
const harness = @import("../core/_test/harness.zig");
const Demo = @import("../demo.zig");
const font = @import("rstd").rgl.font.cache;

const testing = std.testing;
const Harness = harness.Harness;

const Fixture = struct {
    cache: font.Cache,
    h: Harness,
    demo: Demo,

    fn init(self: *Fixture) !void {
        self.cache = .init(testing.allocator);
        errdefer self.cache.deinit();
        const main = try fonts.open(&self.cache, fonts.segoe);
        const code = try fonts.open(&self.cache, fonts.consolas);
        self.demo = .{ .fonts = .{ .main = main, .code = code } };
        self.h = .init(&self.cache);
        self.h.theme = dark_theme.theme;
    }

    fn deinit(self: *Fixture) void {
        self.h.deinit();
        self.cache.deinit();
    }

    fn frame(self: *Fixture) !void {
        const ui = try self.h.begin();
        try self.demo.build(ui, 96);
        try self.h.end();
    }

    /// The box keyed by `string` under its nearest keyed ancestor.
    fn box(self: *Fixture, string: []const u8) !*core.Box {
        const root = self.h.state.rootBox() orelse return error.TestUnexpectedResult;
        var it: ?*core.Box = root;
        while (it) |b| : (it = b.recDfPre(root).next) {
            var seed: core.Key = .zero;
            var p = b.parent;
            while (p) |a| : (p = a.parent) if (!a.key.isZero()) {
                seed = a.key;
                break;
            };
            if (b.key.eql(.fromString(seed, string))) return b;
        }
        return error.TestUnexpectedResult;
    }

    fn center(self: *Fixture, string: []const u8) !core.PointF32 {
        return (try self.box(string)).rect.center();
    }
};

test "demo: a menu opens on press under its name, and hovering another switches to it" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.frame();
    try f.frame();
    const file = try f.center("File");
    try f.h.moveMouse(file.x, file.y);
    try f.frame();
    try f.h.press(.left);
    try f.frame();
    try f.h.release(.left);
    try f.frame();
    try testing.expect(f.h.state.ctxMenuIsOpen(.fromString(.zero, "File")));
    const edit = try f.center("Edit");
    try f.h.moveMouse(edit.x, edit.y);
    try f.frame();
    try f.frame();
    try testing.expect(f.h.state.ctxMenuIsOpen(.fromString(.zero, "Edit")));
}

test "demo: dragging the splitter moves the panels, no panel under 50 pixels" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.frame();
    try f.frame();
    const split = try f.center("###split_x");
    try f.h.moveMouse(split.x, split.y);
    try f.frame();
    try f.h.press(.left);
    try f.frame();
    try f.h.moveMouse(split.x + 40, split.y);
    try f.frame();
    try testing.expect(f.demo.split.x > 0.39 and f.demo.split.x < 0.41);
    try f.h.moveMouse(-500, split.y);
    try f.frame();
    try f.h.release(.left);
    try f.frame();
    const content_width: f32 = 400 - 2 * 11 * 0.2;
    try testing.expectApproxEqAbs(50 / content_width, f.demo.split.x, 1e-4);
}

test "demo: a right click opens the panel menu, a command closes it and shows in the status" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.frame();
    try f.frame();
    const panel = try f.center("panel_box_code");
    try f.h.moveMouse(panel.x, panel.y);
    try f.frame();
    try f.h.press(.right);
    try f.frame();
    try f.h.release(.right);
    try f.frame();
    try f.frame();
    try testing.expect(f.h.state.ctxMenuIsOpen(.fromString(.zero, "###panel_menu")));
    for (0..3) |_| try f.frame();
    const copy = try f.center("###cmd_Copy");
    try f.h.moveMouse(copy.x, copy.y);
    try f.frame();
    try f.h.press(.left);
    try f.frame();
    try f.h.release(.left);
    try f.frame();
    try testing.expectEqualStrings("Copy", f.demo.status);
    try f.frame();
    try testing.expect(!f.h.state.anyCtxMenuIsOpen());
}

test "demo: a tab is chosen by pressing it" {
    var f: Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.frame();
    try f.frame();
    const tab = try f.center("hello.c##tab_code");
    try f.h.moveMouse(tab.x, tab.y);
    try f.frame();
    try f.h.press(.left);
    try f.frame();
    try testing.expectEqual(@as(usize, 1), f.demo.selected[1]);
}
