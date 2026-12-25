//! Tests: the designer's commands act on the form of the tab they run in;
//! the editing commands' keys select, nudge, copy, delete and paste
//! controls of a designer tab with the focus; tab-order mode leaves only
//! itself, undo and save; a form switches between its text and its
//! designer once saved; the Edit menu reaches the designer focused.

const std = @import("std");
const clip = @import("../../code/clip.zig");
const core = @import("../../ui/core/__root__.zig");
const design_commands = @import("../design_commands.zig");
const designer_view = @import("../designer_view.zig");
const frame_test = @import("frame.zig");
const geometry = @import("../../designer/geometry.zig");
const text_view = @import("../text_view.zig");
const Design = @import("../../designer/Design.zig");
const Form = @import("../../form/Form.zig");
const Panel = @import("../../ui/panels/Panel.zig");
const Session = @import("../../designer/Session.zig");

const testing = std.testing;
const Fixture = frame_test.Fixture;
const m = core.wm.modifier;

/// A fixture with the form `name` in a temporary folder open in a
/// designer tab, which has the focus.
pub const Opened = struct {
    tmp: testing.TmpDir,
    arena: std.heap.ArenaAllocator,
    f: Fixture,
    path: []const u8,
    tab: *Panel.Tab,
    d: *Design,

    pub fn init(self: *Opened, name: []const u8) !void {
        self.tmp = testing.tmpDir(.{});
        errdefer self.tmp.cleanup();
        self.arena = .init(testing.allocator);
        errdefer self.arena.deinit();
        self.path = try self.arena.allocator().print(".zig-cache/tmp/{s}/{s}", .{ self.tmp.sub_path, name });
        try self.f.init();
        errdefer self.f.deinit();
        self.f.frame.io = testing.io;
        try self.f.frame.queue.push("open", .{ .string = self.path });
        for (0..3) |_| try self.f.step();
        self.tab = self.f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
        self.d = self.f.frame.targetDesign() orelse return error.TestUnexpectedResult;
    }

    pub fn deinit(self: *Opened) void {
        self.f.deinit();
        self.arena.deinit();
        self.tmp.cleanup();
    }

    pub fn run(self: *Opened, name: []const u8) !void {
        try self.f.frame.queue.push(name, .{ .tab = self.tab.id });
        try self.f.step();
    }

    fn control(self: *Opened, i: usize) Form.Control {
        return self.d.session.controls.items[i];
    }
};

test "ide design commands: align, duplicate and order act on the tab's form" {
    var o: Opened = undefined;
    try o.init("a.form.zig");
    defer o.deinit();
    const session = &o.d.session;
    _ = try session.add(.button, 40, 20);
    _ = try session.add(.button, 80, 60);
    try session.selectAll();
    try o.run("align_lefts");
    try testing.expectEqual(o.control(0).x, o.control(1).x);
    try o.run("duplicate");
    try testing.expectEqual(@as(usize, 4), session.controls.items.len);
    try testing.expectEqual(@as(usize, 2), session.selection.count());
    try o.run("send_to_back");
    try testing.expect(session.selection.contains(0));

    // tab-order mode leaves only itself, undo and save
    try o.run("tab_order");
    try testing.expect(o.d.tab_order);
    try o.run("duplicate");
    try testing.expectEqual(@as(usize, 4), session.controls.items.len);
    try o.run("undo");
    try testing.expectEqual(@as(usize, 0), session.selection.count());
    try o.run("tab_order");
    try testing.expect(!o.d.tab_order);
}

test "ide design commands: the editing keys select, nudge, copy, delete and paste controls" {
    var o: Opened = undefined;
    try o.init("k.form.c");
    defer o.deinit();
    const session = &o.d.session;
    _ = try session.add(.button, 40, 20);
    _ = try session.add(.label, 40, 80);
    session.selectNone();
    try o.f.key(.a, m.ctrl);
    try testing.expectEqual(@as(usize, 2), session.selection.count());
    try o.f.key(.right, 0);
    try testing.expectEqual(@as(i16, 40 + geometry.grid), o.control(0).x);
    try o.f.key(.down, 0);
    try testing.expectEqual(@as(i16, 80 + geometry.grid), o.control(1).y);

    // the copy goes to the frame's clipboard text, in the form's language
    try o.f.h.push(.{ .kind = .press, .key = .c, .modifiers = m.ctrl });
    try o.f.step();
    const copied = try o.arena.allocator().dupe(u8, o.f.h.state.output.clipboard_text orelse return error.TestUnexpectedResult);
    try testing.expect(std.mem.find(u8, copied, "#include") != null);
    try o.f.h.push(.{ .kind = .release, .key = .c, .modifiers = m.ctrl });
    try o.f.step();

    try o.f.key(.delete, 0);
    try testing.expectEqual(@as(usize, 0), session.controls.items.len);
    try o.f.frame.queue.push("wm_event", .{ .event = .{ .kind = .text, .flags = core.event_flag.paste, .string = copied } });
    try o.f.step();
    try testing.expectEqual(@as(usize, 2), session.controls.items.len);
    try testing.expectEqual(@as(usize, 2), session.selection.count());

    // a paste of other text says why it did nothing
    try o.f.frame.queue.push("wm_event", .{ .event = .{ .kind = .text, .flags = core.event_flag.paste, .string = "hello" } });
    try o.f.step();
    try testing.expectEqual(@as(usize, 2), session.controls.items.len);
    try testing.expect(std.mem.startsWith(u8, o.f.frame.status, "The clipboard holds no controls"));

    // escape puts the tool down
    o.d.tool = .button;
    try o.f.key(.esc, 0);
    try testing.expect(o.d.tool == null);
}

test "ide design commands: a form switches to its text and back, its changes not saved and all" {
    var o: Opened = undefined;
    try o.init("v.form.zig");
    defer o.deinit();
    _ = try o.d.session.add(.button, 40, 20);
    try o.run("view_code");
    try testing.expectEqualStrings(text_view.name, o.tab.view);
    for (0..2) |_| try o.f.step();
    // the text tab shows the form's buffer, with the change; the form stays for it
    try testing.expect(o.f.frame.designs.find(o.path) != null);
    const doc = o.f.frame.documents.find(o.path) orelse return error.TestUnexpectedResult;
    try testing.expect(doc.buf.isModified());
    const text = try doc.buf.slice(o.arena.allocator(), .{ .min = 0, .max = doc.buf.len() });

    // a change to the text is in the form the designer shows
    const at = std.mem.find(u8, text, "button1") orelse return error.TestUnexpectedResult;
    try doc.buf.replace(.{ .min = at, .max = at + "button1".len }, "go");
    try o.run("view_designer");
    try testing.expectEqualStrings(designer_view.name, o.tab.view);
    try o.f.step();
    const d = o.f.frame.targetDesign() orelse return error.TestUnexpectedResult;
    try testing.expectEqualStrings("go", d.session.controls.items[0].name);
    // the designer's undo takes the button away, and the typing after it along
    try o.run("undo");
    try testing.expectEqual(0, d.session.controls.items.len);
    try testing.expect(!doc.buf.isModified());
}

test "ide design commands: the Edit menu's select all selects the controls of the designer focused" {
    var o: Opened = undefined;
    try o.init("e.form.zig");
    defer o.deinit();
    const session = &o.d.session;
    _ = try session.add(.button, 40, 20);
    _ = try session.add(.label, 40, 80);
    session.selectNone();
    try o.f.click(.left, "Edit");
    for (0..6) |_| try o.f.step();
    try o.f.click(.left, "###cmd_select_all");
    for (0..2) |_| try o.f.step();
    try testing.expectEqual(@as(usize, 2), session.selection.count());
}

// a group box with a button in it, the box selected
fn addBoxed(session: *Session) !void {
    const box = try session.add(.groupbox, 8, 8);
    _ = try session.add(.button, 20, 32);
    try session.selection.only(testing.allocator, box);
}

test "ide design commands: deleting a group box with controls in it asks in the window" {
    var o: Opened = undefined;
    try o.init("g.form.zig");
    defer o.deinit();
    const session = &o.d.session;
    try addBoxed(session);
    // cancel leaves everything
    try o.f.key(.delete, 0);
    try testing.expect(o.d.remove_asked != null);
    try testing.expectEqual(2, session.controls.items.len);
    try o.f.step();
    try testing.expect(o.f.frame.panel_frame.query_open);
    try o.f.popupKey(.esc);
    try testing.expectEqual(null, o.d.remove_asked);
    try testing.expectEqual(2, session.controls.items.len);
    try o.f.step();
    try testing.expect(!o.f.frame.panel_frame.query_open);
    // leave them: the box alone goes
    try o.f.key(.delete, 0);
    try o.f.step();
    try o.f.click(.left, "Leave Them###popup_more");
    try testing.expectEqual(1, session.controls.items.len);
    try testing.expectEqual(.button, o.control(0).kind);
    try testing.expect(try session.undo());
    // delete them, by Return
    try o.f.key(.delete, 0);
    try o.f.step();
    try o.f.popupKey(.@"return");
    try testing.expectEqual(0, session.controls.items.len);
    try testing.expect(try session.undo());
    try testing.expectEqual(2, session.controls.items.len);
    // an empty one goes at once
    try session.begin();
    try session.dragSelected(200, 200, .stay);
    try session.end();
    try o.f.key(.delete, 0);
    try testing.expectEqual(null, o.d.remove_asked);
    try testing.expectEqual(1, session.controls.items.len);
}

test "ide design commands: a copied group box pastes with what lies in it, once each, into either language" {
    for ([_][]const u8{ "p.form.zig", "p.form.c" }) |name| {
        var o: Opened = undefined;
        try o.init(name);
        defer o.deinit();
        const session = &o.d.session;
        const arena = o.arena.allocator();
        try addBoxed(session);
        const event: core.Event = .{ .kind = .edit, .flags = core.event_flag.copy };
        const alone = try design_commands.apply(arena, o.d, &event);
        const text = alone.copy orelse return error.TestUnexpectedResult;
        try testing.expectEqual(2, (try clip.parse(arena, text)).len);
        try testing.expectEqual(2, session.controls.items.len);
        // the button selected too is copied once
        try session.selectAll();
        const both = try design_commands.apply(arena, o.d, &event);
        try testing.expectEqualStrings(text, both.copy orelse return error.TestUnexpectedResult);
        _ = try design_commands.apply(arena, o.d, &.{ .kind = .text, .flags = core.event_flag.paste, .string = text });
        try testing.expectEqual(4, session.controls.items.len);
        try testing.expectEqual(o.control(1).x - o.control(0).x, o.control(3).x - o.control(2).x);
        try testing.expectEqual(o.control(1).y - o.control(0).y, o.control(3).y - o.control(2).y);
        try testing.expectEqualSlices(usize, &.{2}, session.selection.items.items);
        try testing.expect(try session.undo());
        try testing.expectEqual(2, session.controls.items.len);
    }
}

test "ide design commands: a cut group box takes to the clipboard what goes with it" {
    var o: Opened = undefined;
    try o.init("u.form.zig");
    defer o.deinit();
    const session = &o.d.session;
    const arena = o.arena.allocator();
    try addBoxed(session);
    const event: core.Event = .{ .kind = .edit, .flags = core.event_flag.copy | core.event_flag.delete };
    // nothing is copied until it is answered
    const asked = try design_commands.apply(arena, o.d, &event);
    try testing.expect(asked.took and asked.copy == null);
    try testing.expectEqual(.cut, o.d.remove_asked);
    o.d.remove_asked = null;
    const alone = try design_commands.remove(arena, o.d, true, .stay);
    try testing.expectEqual(1, (try clip.parse(arena, alone.copy orelse return error.TestUnexpectedResult)).len);
    try testing.expect(try session.undo());
    const both = try design_commands.remove(arena, o.d, true, .with);
    try testing.expectEqual(2, (try clip.parse(arena, both.copy orelse return error.TestUnexpectedResult)).len);
    try testing.expectEqual(0, session.controls.items.len);
    // through the window
    try testing.expect(try session.undo());
    _ = try design_commands.apply(arena, o.d, &event);
    try o.f.step();
    try o.f.popupKey(.@"return");
    try testing.expectEqual(0, session.controls.items.len);
}
