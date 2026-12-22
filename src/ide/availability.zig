//! Which commands of the Edit and Format menus can run now, and whether
//! tab-order mode is on, for the menus and the palette: those that have
//! nothing to act on in the focused tab are unavailable, as the old
//! designer window grayed them (#160). Other commands always can.

const std = @import("std");
const design_commands = @import("design_commands.zig");
const designer_view = @import("designer_view.zig");
const properties_view = @import("properties_view.zig");
const ui = @import("../ui/__root__.zig");
const Design = @import("../designer/Design.zig");
const Frame = @import("Frame.zig");

const Availability = ui.commands.Availability;
const Status = Availability.Status;

/// The frame's availability; `frame` must not move.
pub fn of(frame: *Frame) Availability {
    return .{ .ctx = frame, .func = status };
}

/// The Edit menu's commands of the interface library, which reach the
/// view with the focus as events.
const Editing = enum { cut, copy, paste, delete_single, select_all };

fn status(ctx: *anyopaque, name: []const u8) Status {
    const frame: *Frame = @ptrCast(@alignCast(ctx));
    const id = ui.panels.commands.regsFromTree(frame.tree).tab;
    const kind = std.meta.stringToEnum(design_commands.Kind, name);
    const editing = std.meta.stringToEnum(Editing, name);
    const history = std.mem.eql(u8, name, "undo") or std.mem.eql(u8, name, "redo");
    const checkable: ?bool = if (kind == .tab_order) false else null;
    if (kind == null and editing == null and !history) return .{};
    if (history and properties_view.fieldEdited(frame, id)) return .{ .enabled = false };
    if (frame.textTab(id)) |t| {
        const d = frame.documents.find(t.expr) orelse return .{ .enabled = false, .checked = checkable };
        if (history) return .{ .enabled = if (std.mem.eql(u8, name, "undo")) d.buf.history.done() > 0 else d.buf.history.undone > 0 };
        if (editing == .paste) return .{ .enabled = frame.clipboard_has_text };
        return .{ .enabled = editing != null or kind == .view_designer or kind == .new_form, .checked = checkable };
    }
    if (frame.commandDesign(id)) |d| {
        // the toolbox's and the properties' fields take the editing commands
        const own = if (frame.tree.tabFromId(id)) |t| std.mem.eql(u8, t.view, designer_view.name) else false;
        if (own or editing == null) return designStatus(frame, d, name, kind, editing);
    }
    // another view takes the editing commands as it will
    if (editing == .paste) return .{ .enabled = frame.clipboard_has_text };
    return .{ .enabled = editing != null or kind == .new_form, .checked = checkable };
}

fn designStatus(frame: *const Frame, d: *const Design, name: []const u8, kind: ?design_commands.Kind, editing: ?Editing) Status {
    const s = &d.session;
    if (kind == .tab_order) return .{ .enabled = !d.busy, .checked = d.tab_order };
    if (std.mem.eql(u8, name, "undo")) return .{ .enabled = !d.busy and s.canUndo() };
    if (std.mem.eql(u8, name, "redo")) return .{ .enabled = !d.busy and s.canRedo() };
    if (d.busy or d.tab_order) return .{ .enabled = kind == .new_form };
    const selected = s.selection.count() != 0;
    if (editing) |e| return .{ .enabled = switch (e) {
        .cut, .copy, .delete_single => selected,
        .paste => frame.clipboard_has_text,
        .select_all => s.controls.items.len != 0,
    } };
    return .{ .enabled = switch (kind orelse return .{}) {
        .duplicate, .bring_to_front, .send_to_back, .bring_forward, .send_backward => selected,
        .align_lefts, .align_centers, .align_rights, .align_tops, .align_middles, .align_bottoms => s.canAlign(),
        .space_across, .space_down => s.canSpace(),
        .view_code, .new_form, .save_as, .preview => true,
        .view_designer, .tab_order => false,
    } };
}
