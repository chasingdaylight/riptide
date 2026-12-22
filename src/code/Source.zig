//! A form's file as read: its text, the form it holds, and where in the
//! text each part of the form is

const Form = @import("../form/Form.zig");
const Layout = @import("Layout.zig");
const standard = @import("standard.zig");
const syntax = @import("syntax.zig");

const Source = @This();

language: syntax.Language,
/// The text of each part (`Layout.Part`); Zig's header is empty
texts: [2][]const u8,
/// The form; its controls are in the order of the rows, and their IDs are
/// what the session gave them (the rows' indices when the file was opened)
form: Form,
layout: Layout,
/// C: the names the files declare besides the controls, the count and the
/// handlers: the table, the description and the header's macros
c_names: []const []const u8 = &.{},

/// The names a C form's controls and handlers may not have (`Form.cClash`)
pub fn cNames(self: *const Source) Form.CNames {
    return .{ .own = self.c_names, .standard = &standard.c_names };
}
