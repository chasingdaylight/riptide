//! The properties a properties view shows and sets: the name, text, place,
//! handlers and settings of the primary selected control, or the title,
//! size and handlers of the form when no control is selected. Each field
//! set is one step of the history; what keeps a value from being taken is
//! said in words.

const std = @import("std");

const Session = @import("Session.zig");
const kinds = @import("../form/kinds.zig");

const Allocator = std.mem.Allocator;

pub const Field = enum { name, text, icon, image, pages, x, y, width, height, minimum, maximum, value, min_width, min_height, click, change, select, double_click, got_focus, lost_focus, key_down, character, load, resize, closing };

/// In `Field`'s order
pub const labels = [_][]const u8{ "Name", "Text", "Icon", "Image", "Pages", "X", "Y", "Width", "Height", "Minimum", "Maximum", "Value", "Min width", "Min height", "Click", "Change", "Select", "Double click", "Got focus", "Lost focus", "Key down", "Character", "Load", "Resize", "Closing" };
/// In `kinds.Flag`'s order
pub const flag_labels = [_][]const u8{ "Disabled", "Hidden", "Read only", "Password", "Multiline", "Default button", "Sorted" };
/// In `kinds.Alignment`'s order
pub const alignment_labels = [_][]const u8{ "Left", "Center", "Right" };

comptime {
    std.debug.assert(labels.len == @typeInfo(Field).@"enum".field_names.len);
    std.debug.assert(flag_labels.len == @typeInfo(kinds.Flag).@"enum".field_names.len);
    std.debug.assert(alignment_labels.len == @typeInfo(kinds.Alignment).@"enum".field_names.len);
}

const bad_name = "a name is letters, digits and underscores, does not begin with a digit, and is no keyword of C or Zig";

/// The event a field names the handler of, if it does.
fn eventOf(field: Field) ?kinds.Event {
    return switch (field) {
        .click => .click,
        .change => .change,
        .select => .select,
        .double_click => .double_click,
        .got_focus => .got_focus,
        .lost_focus => .lost_focus,
        .key_down => .key_down,
        .character => .character,
        else => null,
    };
}

fn formEventOf(field: Field) ?kinds.FormEvent {
    return switch (field) {
        .load => .load,
        .resize => .resize,
        .closing => .closing,
        else => null,
    };
}

/// The heading over the fields: the control's name and kind, or "Form".
pub fn heading(arena: Allocator, session: *const Session) Allocator.Error![]const u8 {
    const index = session.primary() orelse return "Form";
    const control = &session.controls.items[index];
    return arena.print("{s} ({s})", .{ control.name, control.kind.info().label });
}

/// Whether `field` is shown for the primary control, or for the form.
pub fn shown(session: *const Session, field: Field) bool {
    const index = session.primary() orelse return switch (field) {
        .text, .icon, .width, .height, .min_width, .min_height, .load, .resize, .closing => true,
        else => false,
    };
    if (eventOf(field)) |event| return session.controls.items[index].kind.info().has(event);
    return switch (field) {
        .pages => session.controls.items[index].kind == .tabs,
        .minimum, .maximum, .value => session.controls.items[index].kind.info().ranged,
        .image => session.controls.items[index].kind.info().shows_image,
        .icon, .min_width, .min_height, .load, .resize, .closing => false,
        // a picture shows its image, not a text
        .text => session.controls.items[index].kind != .picture,
        else => true,
    };
}

/// The field's value as text, in `arena`.
pub fn value(arena: Allocator, session: *const Session, field: Field) Allocator.Error![]const u8 {
    const form = &session.form;
    const index = session.primary() orelse return switch (field) {
        .text => form.title,
        .icon => form.icon,
        .width => arena.print("{d}", .{form.width}),
        .height => arena.print("{d}", .{form.height}),
        .min_width => arena.print("{d}", .{form.min_width}),
        .min_height => arena.print("{d}", .{form.min_height}),
        .load => session.formHandler(.load),
        .resize => session.formHandler(.resize),
        .closing => session.formHandler(.closing),
        else => "",
    };
    const control = &session.controls.items[index];
    if (eventOf(field)) |event| return session.handler(index, event);
    return switch (field) {
        .name => control.name,
        .text => control.text,
        .image => control.image,
        .pages => std.mem.join(arena, page_separator, control.pages),
        .x => arena.print("{d}", .{control.x}),
        .y => arena.print("{d}", .{control.y}),
        .width => arena.print("{d}", .{control.width}),
        .height => arena.print("{d}", .{control.height}),
        .minimum => arena.print("{d}", .{control.minimum}),
        .maximum => arena.print("{d}", .{control.maximum}),
        .value => arena.print("{d}", .{control.value}),
        else => "",
    };
}

/// Sets `field` to what `text` says, as one step. Returns null, or why it
/// was not taken, in `arena`.
pub fn set(arena: Allocator, session: *Session, field: Field, text: []const u8) Allocator.Error!?[]const u8 {
    const trimmed = std.mem.trim(u8, text, " \t");
    switch (field) {
        .x, .y, .width, .height, .min_width, .min_height, .minimum, .maximum, .value => {
            const n = std.fmt.parseInt(i32, trimmed, 10) catch return try arena.print("\"{s}\" is no whole number.", .{trimmed});
            return setNumber(session, field, n);
        },
        else => {},
    }
    const index = session.primary() orelse {
        if (field == .text) return setText(arena, session, null, text);
        if (field == .icon) {
            session.setIcon(trimmed) catch |err| return switch (err) {
                error.OutOfMemory => error.OutOfMemory,
                error.BadIcon => try arena.print("\"{s}\" is not the path of an .ico file relative to the form's file, without a quote or a colon.", .{trimmed}),
            };
            return null;
        }
        const event = formEventOf(field) orelse return null;
        session.setFormHandler(event, trimmed) catch |err| return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.BadName => try arena.print("\"{s}\" cannot name a function: " ++ bad_name ++ ".", .{trimmed}),
            error.Clash => clash(arena, session, trimmed, .function),
            error.Mismatch => try arena.print(Session.mismatch_message, .{trimmed}),
        };
        return null;
    };
    if (eventOf(field)) |event| {
        session.setHandler(index, event, trimmed) catch |err| return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.BadName => try arena.print("\"{s}\" cannot name a function: " ++ bad_name ++ ".", .{trimmed}),
            error.NoSuchEvent => try arena.print("A {s} has no such event.", .{session.controls.items[index].kind.info().label}),
            error.Clash => clash(arena, session, trimmed, .function),
            error.Mismatch => try arena.print(Session.mismatch_message, .{trimmed}),
        };
        return null;
    }
    return switch (field) {
        .name => {
            session.rename(index, trimmed) catch |err| return switch (err) {
                error.OutOfMemory => error.OutOfMemory,
                error.BadName => try arena.print("\"{s}\" cannot be a name: " ++ bad_name ++ ".", .{trimmed}),
                error.DuplicateName => try arena.print("Another control is named \"{s}\".", .{trimmed}),
                error.Clash => clash(arena, session, trimmed, .control),
            };
            return null;
        },
        .text => setText(arena, session, index, text),
        .image => {
            session.setImage(index, trimmed) catch |err| return switch (err) {
                error.OutOfMemory => error.OutOfMemory,
                error.BadImage => try arena.print("\"{s}\" is not the path of an .ico or .bmp file relative to the form's file, without a quote or a colon.", .{trimmed}),
            };
            return null;
        },
        .pages => if (session.controls.items[index].kind == .tabs) setPages(arena, session, index, trimmed) else null,
        else => null,
    };
}

/// What the pages' titles are written apart with
const page_separator = " | ";

/// Sets a tab control's pages from their titles written apart with `|`
fn setPages(arena: Allocator, session: *Session, index: usize, text: []const u8) Allocator.Error!?[]const u8 {
    var titles: std.ArrayList([]const u8) = .empty;
    if (text.len != 0) {
        var it = std.mem.splitScalar(u8, text, '|');
        while (it.next()) |part| {
            const title = std.mem.trim(u8, part, " \t");
            if (title.len == 0) return "A page has no title; write the titles apart with |.";
            try titles.append(arena, title);
        }
    }
    session.setPages(index, titles.items) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidUtf8 => try arena.dupe(u8, "The text is not valid UTF-8."),
        error.PageInUse => try arena.dupe(u8, "A control is on a page that would go; move it off first."),
    };
    return null;
}

/// Why C refuses `name` for a control or a function
fn clash(arena: Allocator, session: *const Session, name: []const u8, as: Session.NameUse) Allocator.Error!?[]const u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    const with = session.cClashOf(name, as) orelse return "";
    with.say(&out.writer, name) catch return error.OutOfMemory;
    out.writer.writeByte('.') catch return error.OutOfMemory;
    return out.written();
}

fn setText(arena: Allocator, session: *Session, index: ?usize, text: []const u8) Allocator.Error!?[]const u8 {
    session.setText(index, text) catch |err| return switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        error.InvalidUtf8 => try arena.dupe(u8, "The text is not valid UTF-8."),
    };
    return null;
}

fn setNumber(session: *Session, field: Field, n: i32) Allocator.Error!?[]const u8 {
    const form = &session.form;
    const index = session.primary() orelse {
        try switch (field) {
            .width => session.resizeForm(n, form.height),
            .height => session.resizeForm(form.width, n),
            .min_width => session.setMinSize(n, form.min_height),
            .min_height => session.setMinSize(form.min_width, n),
            else => {},
        };
        return null;
    };
    const control = &session.controls.items[index];
    var range = [3]i32{ control.minimum, control.maximum, control.value };
    var r = Session.rect(control);
    switch (field) {
        .x => {
            try session.moveTo(index, n, r.y);
            return null;
        },
        .y => {
            try session.moveTo(index, r.x, n);
            return null;
        },
        .width => r.width = n,
        .height => r.height = n,
        .minimum, .maximum, .value => {
            range[@backingInt(field) - @backingInt(Field.minimum)] = n;
            session.setRange(index, range[0], range[1], range[2]) catch |err| return switch (err) {
                error.OutOfMemory => error.OutOfMemory,
                // not shown then
                error.NoRange => null,
                error.BadRange => "The maximum must be above the minimum, and the value between them.",
            };
            return null;
        },
        else => return null,
    }
    try session.place(index, r);
    return null;
}

/// Whether the primary control has `flag`'s setting; the form has none.
pub fn hasFlag(session: *const Session, flag: kinds.Flag) bool {
    const index = session.primary() orelse return false;
    return session.controls.items[index].kind.info().hasFlag(flag);
}

pub fn flagOn(session: *const Session, flag: kinds.Flag) bool {
    const index = session.primary() orelse return false;
    return session.controls.items[index].flags.contains(flag);
}

/// Turns the primary control's `flag` on or off, as one step.
pub fn setFlag(session: *Session, flag: kinds.Flag, on: bool) Allocator.Error!void {
    const index = session.primary() orelse return;
    session.setFlag(index, flag, on) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // not shown then
        error.NoSuchFlag => {},
    };
}

/// The primary control's alignment, if it lines up its text.
pub fn alignment(session: *const Session) ?kinds.Alignment {
    const index = session.primary() orelse return null;
    const control = &session.controls.items[index];
    return if (control.kind.info().aligns) control.alignment else null;
}

/// Sets the primary control's alignment, as one step.
pub fn setAlignment(session: *Session, to: kinds.Alignment) Allocator.Error!void {
    const index = session.primary() orelse return;
    session.setAlignment(index, to) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // not shown then
        error.NoAlignment => {},
    };
}

/// A side of the form a control can keep to
pub const Side = enum { left, top, right, bottom };
/// In `Side`'s order
pub const side_labels = [_][]const u8{ "Left", "Top", "Right", "Bottom" };
/// In `kinds.Dock`'s order
pub const dock_labels = [_][]const u8{ "None", "Top", "Bottom", "Left", "Right", "Fill" };

comptime {
    std.debug.assert(side_labels.len == @typeInfo(Side).@"enum".field_names.len);
    std.debug.assert(dock_labels.len == @typeInfo(kinds.Dock).@"enum".field_names.len);
}

/// The sides the primary control keeps to, if it can be anchored and docked
pub fn anchorSides(session: *const Session) ?kinds.Anchor.Sides {
    const index = session.primary() orelse return null;
    const control = &session.controls.items[index];
    if (control.kind.info().bottom) return null;
    return control.anchor.sides();
}

/// Has the primary control keep to `side` or not, as one step.
pub fn setAnchorSide(session: *Session, side: Side, on: bool) Allocator.Error!void {
    var sides = anchorSides(session) orelse return;
    switch (side) {
        inline else => |s| @field(sides, @tagName(s)) = on,
    }
    const index = session.primary() orelse return;
    session.setAnchor(index, .of(sides)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // not shown then
        error.PlacesItself => {},
    };
}

/// The edge the primary control is docked at, if it can be docked
pub fn dock(session: *const Session) ?kinds.Dock {
    const index = session.primary() orelse return null;
    const control = &session.controls.items[index];
    return if (control.kind.info().bottom) null else control.dock;
}

/// Docks the primary control at `to`, as one step.
pub fn setDock(session: *Session, to: kinds.Dock) Allocator.Error!void {
    const index = session.primary() orelse return;
    session.setDock(index, to) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // not shown then
        error.PlacesItself => {},
    };
}
