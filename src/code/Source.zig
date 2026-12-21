//! A form's file as read: its text, the form it holds, and where in the
//! text each part of the form is

const Form = @import("../form/Form.zig");
const Layout = @import("Layout.zig");
const syntax = @import("syntax.zig");

language: syntax.Language,
/// The text of each part (`Layout.Part`); Zig's header is empty
texts: [2][]const u8,
/// The form; its controls are in the order of the rows, and their IDs are
/// what the session gave them (the rows' indices when the file was opened)
form: Form,
layout: Layout,
