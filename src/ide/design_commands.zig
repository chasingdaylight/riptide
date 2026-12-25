//! The designer's commands, on the form of the tab they run in, and what
//! the interface library's editing commands (cut, copy, paste, delete,
//! select all, the arrows) do to a form, which they reach as events.

const std = @import("std");
const clip = @import("../code/clip.zig");
const geometry = @import("../designer/geometry.zig");
const tab_order_mode = @import("../designer/tab_order_mode.zig");
const ui = @import("../ui/__root__.zig");
const Design = @import("../designer/Design.zig");
const Form = @import("../form/Form.zig");
const Session = @import("../designer/Session.zig");

const Allocator = std.mem.Allocator;
const Event = ui.core.Event;
const Spec = ui.commands.Spec;
const ef = ui.core.event_flag;

/// The designer's own commands; each is queued by its tag's name.
pub const Kind = enum {
    duplicate,
    align_lefts,
    align_centers,
    align_rights,
    align_tops,
    align_middles,
    align_bottoms,
    space_across,
    space_down,
    bring_to_front,
    send_to_back,
    bring_forward,
    send_backward,
    tab_order,
    view_code,
    view_designer,
    new_form,
    save_as,
    preview,
};

pub const specs = [_]Spec{
    .{ .name = "duplicate", .display_name = "Duplicate", .icon = .duplicate, .description = "Adds copies of the selected controls beside them; in text, copies the selected lines below themselves.", .search_tags = "designer,copy,clone,lines" },
    .{ .name = "align_lefts", .display_name = "Align Lefts", .description = "Aligns the left edges of the selected controls with the first one's.", .search_tags = "designer,format" },
    .{ .name = "align_centers", .display_name = "Align Centers", .description = "Aligns the centers of the selected controls across with the first one's.", .search_tags = "designer,format" },
    .{ .name = "align_rights", .display_name = "Align Rights", .description = "Aligns the right edges of the selected controls with the first one's.", .search_tags = "designer,format" },
    .{ .name = "align_tops", .display_name = "Align Tops", .description = "Aligns the top edges of the selected controls with the first one's.", .search_tags = "designer,format" },
    .{ .name = "align_middles", .display_name = "Align Middles", .description = "Aligns the centers of the selected controls down with the first one's.", .search_tags = "designer,format" },
    .{ .name = "align_bottoms", .display_name = "Align Bottoms", .description = "Aligns the bottom edges of the selected controls with the first one's.", .search_tags = "designer,format" },
    .{ .name = "space_across", .display_name = "Space Evenly Across", .description = "Spaces the selected controls evenly from left to right.", .search_tags = "designer,format,distribute" },
    .{ .name = "space_down", .display_name = "Space Evenly Down", .description = "Spaces the selected controls evenly from top to bottom.", .search_tags = "designer,format,distribute" },
    .{ .name = "bring_to_front", .display_name = "Bring To Front", .description = "Draws the selected controls over all others.", .search_tags = "designer,order,raise" },
    .{ .name = "send_to_back", .display_name = "Send To Back", .description = "Draws the selected controls under all others.", .search_tags = "designer,order,lower" },
    .{ .name = "bring_forward", .display_name = "Bring Forward", .description = "Draws the selected controls one step further up.", .search_tags = "designer,order,raise" },
    .{ .name = "send_backward", .display_name = "Send Backward", .description = "Draws the selected controls one step further down.", .search_tags = "designer,order,lower" },
    .{ .name = "tab_order", .display_name = "Tab Order", .description = "Turns tab-order mode on or off: clicks give the controls their places in the tab order.", .search_tags = "designer,order,focus" },
    .{ .name = "view_code", .display_name = "View Code", .description = "Shows the form of the current designer tab as text.", .search_tags = "designer,text,source,switch" },
    .{ .name = "view_designer", .display_name = "View Designer", .description = "Shows the form's file of the current text tab in the designer.", .search_tags = "designer,form,switch" },
    .{ .name = "new_form", .display_name = "New Form", .icon = .add, .description = "Starts a new form in a file of its own, named first.", .search_tags = "designer,create,file" },
    .{ .name = "save_as", .display_name = "Save As", .icon = .save, .description = "Saves the current form to other files, which it keeps.", .search_tags = "designer,write,file,rename" },
    .{ .name = "preview", .display_name = "Preview", .description = "Shows the form in a window of its own, its controls live, without its handlers.", .search_tags = "designer,run,test,try" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// The Edit menu's commands, which act on text or on a form, then the
/// line commands, which act on text.
pub const edit_menu = [_][]const u8{ "undo", "redo", "older_text_state", "newer_text_state", "", "cut", "copy", "paste", "duplicate", "delete_single", "select_all", "", "toggle_comment", "move_lines_up", "move_lines_down", "duplicate_lines", "sort_lines", "upper_case", "lower_case", "align_cursors" };

/// The Format menu's commands.
pub const format_menu = [_][]const u8{
    "align_lefts",  "align_centers", "align_rights", "",               "align_tops",   "align_middles", "align_bottoms", "",
    "space_across", "space_down",    "",             "bring_to_front", "send_to_back", "bring_forward", "send_backward", "",
    "tab_order",    "",              "preview",
};

/// The letters of the Edit menu's commands: Visual Studio's, then the
/// first free letter of a word of the others.
pub const edit_menu_codepoints = [_]u21{ 'u', 'r', 'x', 'n', 0, 't', 'c', 'p', 'i', 'd', 'a', 0, 'm', 'v', 'w', 'l', 's', 'e', 'o', 'g' };

/// The letters of the Format menu's commands.
pub const format_menu_codepoints = [_]u21{
    'l', 'c', 'r', 0,   't', 'm', 'b', 0,
    'a', 'd', 0,   'f', 'k', 'w', 's', 0,
    'o', 0,   'p',
};

comptime {
    std.debug.assert(edit_menu.len == edit_menu_codepoints.len and format_menu.len == format_menu_codepoints.len);
}

/// Runs `kind` on `d`, but for the view switches and the commands that take
/// a path, which are not about one form. Nothing is done while the mouse works on the form, nor in
/// tab-order mode but leaving it.
pub fn run(d: *Design, kind: Kind) Allocator.Error!void {
    if (d.busy) return;
    if (d.tab_order and kind != .tab_order) return;
    const session = &d.session;
    switch (kind) {
        .duplicate => {
            const before = session.recorded().controls;
            try session.duplicateSelected();
            try d.askPages(before);
        },
        .align_lefts => try session.alignSelected(.lefts),
        .align_centers => try session.alignSelected(.centers),
        .align_rights => try session.alignSelected(.rights),
        .align_tops => try session.alignSelected(.tops),
        .align_middles => try session.alignSelected(.middles),
        .align_bottoms => try session.alignSelected(.bottoms),
        .space_across => try session.spaceSelected(.across),
        .space_down => try session.spaceSelected(.down),
        .bring_to_front => try session.restack(.front),
        .send_to_back => try session.restack(.back),
        .bring_forward => try session.restack(.forward),
        .send_backward => try session.restack(.backward),
        .tab_order => return tab_order_mode.toggle(d),
        // not a change of the form: the window shows it after the frame
        .preview => {
            d.preview_asked = true;
            return;
        },
        .view_code, .view_designer, .new_form, .save_as => return,
    }
    d.changed();
}

/// Undoes or redoes a step of `d`, unless the mouse works on it.
pub fn undo(d: *Design, which: enum { undo, redo }) Allocator.Error!void {
    if (d.busy) return;
    const done = switch (which) {
        .undo => try d.session.undo(),
        .redo => try d.session.redo(),
    };
    // the step's selection would not show in tab-order mode
    if (d.tab_order) d.session.selectNone();
    if (done) d.changed();
}

/// What an event did to a form.
pub const Effect = struct {
    /// Whether the form took the event.
    took: bool = false,
    /// The text to put on the clipboard.
    copy: ?[]const u8 = null,
    /// Why it did nothing.
    why: ?[]const u8 = null,
};

/// Writes `picked` as text into `out.copy`, or why it cannot be into `out.why`.
fn copy(arena: Allocator, d: *const Design, picked: []const Form.Control, out: *Effect) Allocator.Error!void {
    const language = if (d.where) |where| where.language else .zig;
    out.copy = clip.write(arena, language, picked) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CommentInTheWay, error.Unwritable => {
            out.why = "The controls could not be written as a form's file. This is a bug of RIPTIDE.";
            return;
        },
    };
}

/// Deletes the selected controls, or with `cut` moves them to the clipboard
/// with all that goes with them; those in a group box as `contents` says.
pub fn remove(arena: Allocator, d: *Design, cut: bool, contents: Session.Contents) Allocator.Error!Effect {
    const session = &d.session;
    var out: Effect = .{ .took = true };
    if (cut) {
        try copy(arena, d, try session.selected(arena, contents), &out);
        if (out.why != null) return out;
    }
    try session.removeSelected(contents);
    d.changed();
    return out;
}

/// Applies `evt` to `d`, an event of the editing commands: a copy writes
/// the selected controls and what lies in them as text in `arena`, a paste reads its string,
/// the arrows nudge by the grid, select all selects every control, and
/// cancel leaves tab-order mode and puts the tool down.
pub fn apply(arena: Allocator, d: *Design, evt: *const Event) Allocator.Error!Effect {
    const session = &d.session;
    if (evt.kind == .press and evt.slot == .cancel) {
        if (!d.tab_order and d.tool == null) return .{};
        tab_order_mode.leave(d);
        d.tool = null;
        d.changed();
        return .{ .took = true };
    }
    const editing = evt.kind == .edit or (evt.kind == .text and evt.flags & ef.paste != 0) or evt.kind == .navigate;
    if (!editing) return .{};
    if (d.busy or d.tab_order) return .{ .took = true };
    switch (evt.kind) {
        .edit => {
            var out: Effect = .{ .took = true };
            if (session.selection.count() == 0) return out;
            const copies = evt.flags & ef.copy != 0;
            if (evt.flags & ef.delete != 0) {
                // the controls in a group box: the window asks, and `remove` has the answer
                if (try d.askRemove(if (copies) .cut else .delete)) return out;
                return remove(arena, d, copies, .stay);
            }
            if (copies) try copy(arena, d, try session.selected(arena, .with), &out);
            return out;
        },
        .text => {
            const controls = clip.parse(arena, evt.string) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.NotAForm => return .{ .took = true, .why = "The clipboard holds no controls: its text is not a form's file." },
            };
            const before = session.recorded().controls;
            try session.paste(controls);
            try d.askPages(before);
            d.changed();
            return .{ .took = true };
        },
        .navigate => {
            const delta = evt.delta_2s32;
            switch (evt.delta_unit orelse return .{}) {
                // select all is a jump to the start, then one to the end that keeps the mark
                .whole => if (evt.flags & ef.keep_mark != 0 and delta.x == 1 and delta.y == 0) {
                    try session.selectAll();
                    d.changed();
                },
                .char => if (evt.flags & ef.keep_mark == 0 and session.selection.count() > 0) {
                    const before = session.recorded().controls;
                    try session.moveSelected(delta.x * geometry.grid, delta.y * geometry.grid);
                    try d.askPages(before);
                    d.changed();
                },
                else => return .{},
            }
            return .{ .took = true };
        },
        else => return .{},
    }
}
