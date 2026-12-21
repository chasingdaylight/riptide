//! A form: a window and the controls on it, as the designer edits it and
//! the form file holds it. Sizes and positions are pixels at 96 DPI.

const std = @import("std");

const kinds = @import("kinds.zig");

const Form = @This();

/// The name of the form's type in the generated code
name: []const u8,
/// The window's title
title: []const u8 = "",
/// The size of the client area
width: u16 = 480,
height: u16 = 320,
/// Whether closing the form ends the program's message loop
quit_on_close: bool = true,
controls: []const Control = &.{},

pub const Control = struct {
    kind: kinds.Kind,
    /// The name of the control's field in the generated code
    name: []const u8,
    text: []const u8 = "",
    x: i16 = 0,
    y: i16 = 0,
    width: u16,
    height: u16,
    /// The events the project handles
    events: []const kinds.Event = &.{},
};

/// The largest number of controls on a form: their IDs must stay below
/// the ones Windows reserves from 0x8000
pub const max_controls = 4096;

pub const Problem = union(enum) {
    /// A name that is not an identifier in C and Zig, or is one of their keywords
    bad_name: []const u8,
    /// Two controls with one name
    duplicate_name: []const u8,
    /// A control with an event its kind does not have
    no_such_event: struct { control: []const u8, event: kinds.Event },
    /// An event listed twice for one control
    duplicate_event: struct { control: []const u8, event: kinds.Event },
    /// Text that is not UTF-8, in the control (or the form) named
    bad_text: []const u8,
    too_many_controls,

    pub fn format(self: Problem, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .bad_name => |name| try writer.print("\"{s}\" cannot be a name in the generated code", .{name}),
            .duplicate_name => |name| try writer.print("two controls are named \"{s}\"", .{name}),
            .no_such_event => |e| try writer.print("control \"{s}\" has no event \"{t}\"", .{ e.control, e.event }),
            .duplicate_event => |e| try writer.print("control \"{s}\" lists the event \"{t}\" twice", .{ e.control, e.event }),
            .bad_text => |name| try writer.print("the text of \"{s}\" is not UTF-8", .{name}),
            .too_many_controls => try writer.print("more than {d} controls", .{max_controls}),
        }
    }
};

/// The first thing that keeps code from being generated for the form, or null
pub fn problem(form: *const Form) ?Problem {
    if (!isName(form.name)) return .{ .bad_name = form.name };
    if (!std.unicode.utf8ValidateSlice(form.title)) return .{ .bad_text = form.name };
    if (form.controls.len > max_controls) return .too_many_controls;
    for (form.controls, 0..) |*control, i| {
        if (!isName(control.name) or isReserved(control.name)) return .{ .bad_name = control.name };
        for (form.controls[0..i]) |*earlier| {
            if (std.mem.eql(u8, earlier.name, control.name)) return .{ .duplicate_name = control.name };
        }
        if (!std.unicode.utf8ValidateSlice(control.text)) return .{ .bad_text = control.name };
        const info = control.kind.info();
        for (control.events, 0..) |event, j| {
            if (info.notification(event) == null) return .{ .no_such_event = .{ .control = control.name, .event = event } };
            if (std.mem.findScalar(kinds.Event, control.events[0..j], event) != null) {
                return .{ .duplicate_event = .{ .control = control.name, .event = event } };
            }
        }
    }
    return null;
}

/// The index of the control named `name`
pub fn find(form: *const Form, name: []const u8) ?usize {
    for (form.controls, 0..) |*control, i| {
        if (std.mem.eql(u8, control.name, name)) return i;
    }
    return null;
}

/// Whether the project handles any event of the form's controls
pub fn hasEvents(form: *const Form) bool {
    for (form.controls) |*control| {
        if (control.events.len != 0) return true;
    }
    return false;
}

// the fields every generated form has besides its controls
const reserved = [_][]const u8{ "hwnd", "font", "user", "handlers", "create", "run" };

fn isReserved(name: []const u8) bool {
    for (reserved) |r| {
        if (std.mem.eql(u8, r, name)) return true;
    }
    return false;
}

// keywords of C23 and of Zig; a name must be usable as it is in both
const keywords = [_][]const u8{
    "addrspace",   "align",    "alignas",  "alignof",     "allowzero", "and",       "anyframe",
    "anytype",     "asm",      "auto",     "bool",        "break",     "callconv",  "case",
    "catch",       "char",     "comptime", "const",       "constexpr", "continue",  "default",
    "defer",       "do",       "double",   "else",        "enum",      "errdefer",  "error",
    "export",      "extern",   "false",    "float",       "fn",        "for",       "goto",
    "if",          "inline",   "int",      "linksection", "long",      "noalias",   "noinline",
    "nosuspend",   "null",     "nullptr",  "opaque",      "or",        "orelse",    "packed",
    "pub",         "register", "restrict", "resume",      "return",    "short",     "signed",
    "sizeof",      "static",   "struct",   "suspend",     "switch",    "test",      "thread_local",
    "threadlocal", "true",     "try",      "typedef",     "typeof",    "undefined", "union",
    "unreachable", "unsigned", "var",      "void",        "volatile",  "while",
};

/// Whether `name` is an identifier of both C and Zig and a keyword of neither
pub fn isName(name: []const u8) bool {
    if (name.len == 0 or name.len > 64) return false;
    if (std.ascii.isDigit(name[0])) return false;
    for (name) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '_') return false;
    }
    for (keywords) |k| {
        if (std.mem.eql(u8, k, name)) return false;
    }
    return true;
}
