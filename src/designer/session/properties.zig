//! The properties of the session's form and its controls: names, texts,
//! the form's size and the handlers of events, the form's and the controls'

const std = @import("std");

const Form = @import("../../form/Form.zig");
const Session = @import("../Session.zig");
const geometry = @import("../geometry.zig");
const kinds = @import("../../form/kinds.zig");
const pages = @import("pages.zig");

/// Names the control at `index`
pub fn rename(session: *Session, index: usize, name: []const u8) Session.NameError!void {
    if (std.mem.eql(u8, session.controls.items[index].name, name)) return;
    if (!Form.isName(name)) return error.BadName;
    if (session.current().find(name) != null) return error.DuplicateName;
    if (session.cClashOf(name, .control) != null) return error.Clash;
    const old = session.controls.items[index].name;
    session.controls.items[index].name = try session.arena.allocator().dupe(u8, name);
    if (session.controls.items[index].kind == .tabs) pages.renamed(session, old, session.controls.items[index].name);
    try session.commitKept();
}

/// Sets the text of the control at `index`, or the form's title when `index` is null
pub fn setText(session: *Session, index: ?usize, text: []const u8) error{ InvalidUtf8, OutOfMemory }!void {
    const target = if (index) |i| &session.controls.items[i].text else &session.form.title;
    if (std.mem.eql(u8, target.*, text)) return;
    if (!std.unicode.utf8ValidateSlice(text)) return error.InvalidUtf8;
    target.* = try session.arena.allocator().dupe(u8, text);
    try session.commitKept();
}

/// Gives the form the icon at `path`, relative to the form's file; empty
/// for none (`Form.resource_paths`)
pub fn setIcon(session: *Session, path: []const u8) error{ BadIcon, OutOfMemory }!void {
    if (std.mem.eql(u8, session.form.icon, path)) return;
    if (path.len != 0 and !Form.resource_paths.isPath(path, .icon)) return error.BadIcon;
    session.form.icon = try session.arena.allocator().dupe(u8, path);
    try session.commitKept();
}

/// Gives the picture at `index` the image at `path`, relative to the form's
/// file; empty for none (`Form.resource_paths`)
pub fn setImage(session: *Session, index: usize, path: []const u8) error{ BadImage, OutOfMemory }!void {
    const control = &session.controls.items[index];
    if (std.mem.eql(u8, control.image, path)) return;
    if (path.len != 0 and (!control.kind.info().shows_image or !Form.resource_paths.isImage(path))) return error.BadImage;
    control.image = try session.arena.allocator().dupe(u8, path);
    try session.commitKept();
}

/// Sets the size of the form's client area
pub fn resizeForm(session: *Session, width: i32, height: i32) error{OutOfMemory}!void {
    const w = std.math.lossyCast(u16, @max(width, geometry.min_size));
    const h = std.math.lossyCast(u16, @max(height, geometry.min_size));
    if (w == session.form.width and h == session.form.height) return;
    session.form.width = w;
    session.form.height = h;
    try session.commitKept();
}

/// Sets the smallest size the user may make the form's client area; 0 for
/// no limit, along either axis
pub fn setMinSize(session: *Session, width: i32, height: i32) error{OutOfMemory}!void {
    const w = std.math.lossyCast(u16, @max(width, 0));
    const h = std.math.lossyCast(u16, @max(height, 0));
    if (w == session.form.min_width and h == session.form.min_height) return;
    session.form.min_width = w;
    session.form.min_height = h;
    try session.commitKept();
}

/// The name of the function that handles `event` of the control at `index`; empty for none
pub fn handler(session: *const Session, index: usize, event: kinds.Event) []const u8 {
    return session.controls.items[index].handlers.get(event);
}

/// Names the function that handles `event` of the control at `index`;
/// an empty name takes the handler away
pub fn setHandler(session: *Session, index: usize, event: kinds.Event, function: []const u8) Session.HandlerError!void {
    const control = &session.controls.items[index];
    if (std.mem.eql(u8, control.handlers.get(event), function)) return;
    if (!control.kind.info().has(event)) return error.NoSuchEvent;
    if (function.len != 0 and !Form.isName(function)) return error.BadName;
    if (function.len != 0 and session.cClashOf(function, .function) != null) return error.Clash;
    if (function.len != 0 and session.mismatched(function, event.signature())) return error.Mismatch;
    control.handlers.set(event, try session.arena.allocator().dupe(u8, function));
    try session.commitKept();
}

/// The name of the function that handles the form's `event`; empty for none
pub fn formHandler(session: *const Session, event: kinds.FormEvent) []const u8 {
    return session.form.handlers.get(event);
}

/// Names the function that handles the form's `event`; an empty name takes
/// the handler away
pub fn setFormHandler(session: *Session, event: kinds.FormEvent, function: []const u8) error{ BadName, Clash, Mismatch, OutOfMemory }!void {
    if (std.mem.eql(u8, session.form.handlers.get(event), function)) return;
    if (function.len != 0 and !Form.isName(function)) return error.BadName;
    if (function.len != 0 and session.cClashOf(function, .function) != null) return error.Clash;
    if (function.len != 0 and session.mismatched(function, event.signature())) return error.Mismatch;
    session.form.handlers.set(event, try session.arena.allocator().dupe(u8, function));
    try session.commitKept();
}

/// Turns `flag` of the control at `index` on or off
pub fn setFlag(session: *Session, index: usize, flag: kinds.Flag, on: bool) error{ NoSuchFlag, OutOfMemory }!void {
    const control = &session.controls.items[index];
    if (control.flags.contains(flag) == on) return;
    if (!control.kind.info().hasFlag(flag)) return error.NoSuchFlag;
    control.flags.setPresent(flag, on);
    try session.commitKept();
}

/// Sets how the control at `index` lines up its text
pub fn setAlignment(session: *Session, index: usize, alignment: kinds.Alignment) error{ NoAlignment, OutOfMemory }!void {
    const control = &session.controls.items[index];
    if (control.alignment == alignment) return;
    if (!control.kind.info().aligns) return error.NoAlignment;
    control.alignment = alignment;
    try session.commitKept();
}

/// Sets the sides of the form the control at `index` keeps to
pub fn setAnchor(session: *Session, index: usize, anchor: kinds.Anchor) error{ PlacesItself, OutOfMemory }!void {
    const control = &session.controls.items[index];
    if (std.meta.eql(control.anchor, anchor)) return;
    if (control.kind.info().bottom) return error.PlacesItself;
    control.anchor = anchor;
    try session.commitKept();
}

/// Sets the range and value of the control at `index`, a progress bar or slider
pub fn setRange(session: *Session, index: usize, minimum: i32, maximum: i32, value: i32) error{ NoRange, BadRange, OutOfMemory }!void {
    const control = &session.controls.items[index];
    if (control.minimum == minimum and control.maximum == maximum and control.value == value) return;
    if (!control.kind.info().ranged) return error.NoRange;
    if (maximum <= minimum or value < minimum or value > maximum) return error.BadRange;
    control.minimum = minimum;
    control.maximum = maximum;
    control.value = value;
    try session.commitKept();
}

/// Sets the edge the control at `index` is docked at, or none
pub fn setDock(session: *Session, index: usize, dock: kinds.Dock) error{ PlacesItself, OutOfMemory }!void {
    const control = &session.controls.items[index];
    if (control.dock == dock) return;
    if (control.kind.info().bottom) return error.PlacesItself;
    control.dock = dock;
    try session.commitKept();
}
