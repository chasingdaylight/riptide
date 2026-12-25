//! Where in a form's files each thing the designer edits is: what the
//! writer needs to edit the text in place. Offsets are bytes of the file.

/// Which of a form's files: Zig has one, C a source and a header
pub const Part = enum(u1) { body, header };

pub const Span = struct { start: u32, end: u32 };

/// A list in braces: the enumeration's names or the table's rows
pub const List = struct {
    part: Part,
    /// Just after the `{`, and at the `}`
    open: u32,
    close: u32,
    items: []const Span,
};

/// The fields a row, its anchor, a menu item, its shortcut or the form's
/// description can have, in the order the designer writes them
pub const Field = enum { title, icon, kind, text, image, letter, shortcut, key, ctrl, shift, alt, separator, x, y, width, height, disabled, hidden, read_only, password, multiline, default_button, sorted, alignment, anchor, left, top, right, bottom, none, dock, pages, page_count, tab, page, minimum, maximum, value, click, change, select, double_click, got_focus, lost_focus, key_down, character, items, min_width, min_height, load, resize, closing, menu, menu_count, controls, count, tab_order, tab_count };

/// A field of a struct literal as written
pub const Entry = struct {
    field: Field,
    /// From the field's `.` to the end of its value
    whole: Span,
    value: Span,
};

/// A struct literal: a row of the table, or the form's description
pub const Init = struct {
    part: Part,
    open: u32,
    close: u32,
    entries: []const Entry,

    pub fn find(self: *const Init, field: Field) ?*const Entry {
        for (self.entries) |*entry| {
            if (entry.field == field) return entry;
        }
        return null;
    }
};

/// A menu item as written
pub const MenuItem = struct {
    init: Init,
    /// Its shortcut's struct literal, when it has one
    shortcut: ?Init = null,
    /// Its submenu's list, when it has one
    items: ?List = null,
};

/// A declaration of a handler in C's header: `void NAME(RiptideForm *form);` and the like
pub const Prototype = struct { name: []const u8, line: Span };

/// The enumeration of the controls' names; in C it ends with the count, which is not a control
names: List,
/// The table's rows, one per name
rows: List,
row_inits: []const Init,
/// C: the name in each row's designator (`[HELLO_NAME]`); empty for Zig
designators: []const Span = &.{},
description: Init,
/// The tab order's list of names, when the form has one
tab_order: ?List = null,
/// The names in it, each without Zig's `.`
tab_names: []const Span = &.{},
/// The menu bar's list, when the form has a menu
menu: ?List = null,
/// Its items, in the order of `Form.menu`
menu_items: []const MenuItem = &.{},
/// C: the handlers' declarations in the header
prototypes: []const Prototype = &.{},
/// C: where a new declaration goes: the end of the line of the last, or of the description's `extern`
prototype_anchor: u32 = 0,
