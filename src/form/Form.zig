//! A form: a window and the controls on it, as the designer edits it and
//! the form's file holds it. Sizes and positions are pixels at 96 DPI.

const std = @import("std");

const kinds = @import("kinds.zig");
pub const pages = @import("pages.zig");
pub const menus = @import("menu.zig");
pub const resource_paths = @import("resource_paths.zig");

const Form = @This();

/// The window's title
title: []const u8 = "",
/// The window's icon, by a path to an `.ico` file relative to the form's
/// file; empty for Windows's own (`resource_paths`)
icon: []const u8 = "",
/// The size of the client area
width: u16 = 480,
height: u16 = 320,
/// The smallest the user may make the client area; 0 for no limit
min_width: u16 = 0,
min_height: u16 = 0,
/// The functions that handle the form's own events
handlers: FormHandlers = .initFill(""),
/// What the names of new controls begin with: C's carry the form's prefix
/// in capitals (`HELLO_BUTTON1`), Zig's none (`button1`)
prefix: []const u8 = "",
controls: []const Control = &.{},
/// The order the Tab key takes the controls in, by their IDs; null for the
/// order of `controls`, which is always the drawing order
tab_order: ?[]const u32 = null,
/// The menu bar's items, depth first; empty for none
menu: []const menus.Item = &.{},

/// The name of the function that handles each event; empty for none
pub const Handlers = std.EnumArray(kinds.Event, []const u8);
/// The name of the function that handles each of the form's own events; empty for none
pub const FormHandlers = std.EnumArray(kinds.FormEvent, []const u8);

pub const Control = struct {
    /// Which control this is while the form is edited, the same through
    /// renames and moves: the writer matches controls with rows by it
    id: u32 = 0,
    kind: kinds.Kind,
    /// Its name in the form's enumeration of its controls
    name: []const u8,
    text: []const u8 = "",
    /// The image a picture shows, by the path of its `.ico` or `.bmp` file
    /// relative to the form's file (`resource_paths`); empty for none
    image: []const u8 = "",
    x: i16 = 0,
    y: i16 = 0,
    width: u16,
    height: u16,
    /// Its settings that are on; only those its kind has
    flags: kinds.Flags = .empty,
    /// How it lines up its text, for a kind that does
    alignment: kinds.Alignment = .left,
    /// How it follows the form's edges when the form is resized
    anchor: kinds.Anchor = .{},
    dock: kinds.Dock = .none,
    /// A tab control's pages, by their titles
    pages: []const []const u8 = &.{},
    /// The tab control the control is on a page of, by its name, and that
    /// page, counted from 1; empty and 0 for none
    tab: []const u8 = "",
    page: u16 = 0,
    /// A progress bar's or slider's range and value
    minimum: i32 = 0,
    maximum: i32 = 100,
    value: i32 = 0,
    handlers: Handlers = .initFill(""),
};

/// The largest number of controls on a form: their IDs must stay below
/// the ones Windows reserves from 0x8000
pub const max_controls = 4096;

pub const Problem = union(enum) {
    /// A name that is not an identifier in C and Zig, or is one of their keywords
    bad_name: []const u8,
    /// Two controls with one name
    duplicate_name: []const u8,
    /// A control with a handler for an event its kind does not have
    no_such_event: struct { control: []const u8, event: kinds.Event },
    /// A control with a setting its kind does not have
    no_such_flag: struct { control: []const u8, flag: kinds.Flag },
    /// A control that lines up its text, of a kind that does not
    no_alignment: []const u8,
    /// An anchor or a dock on a control that places itself (a status bar)
    places_itself: []const u8,
    /// A function named for events whose handlers take or give different things
    mixed_handler: []const u8,
    /// Pages on a control that is not a tab control
    no_pages: []const u8,
    /// A status bar on a page
    on_page: []const u8,
    /// A page that is not one of a tab control's
    bad_page: []const u8,
    /// A tab control on a page of itself, or of a tab control on its pages
    page_loop: []const u8,
    /// A range or value on a control that holds none
    no_range: []const u8,
    /// A range whose maximum is not above its minimum, or a value outside it
    bad_range: []const u8,
    /// Text that is not UTF-8, in the control named (or the title, when empty)
    bad_text: []const u8,
    /// An icon that is not a path to an `.ico` file relative to the form's (`resource_paths.isPath`)
    bad_icon,
    /// An image on a control that shows none
    no_image: []const u8,
    /// An image that is not a path to an `.ico` or `.bmp` file relative to the form's
    bad_image: []const u8,
    too_many_controls,
    /// A tab order that does not name each control once
    bad_tab_order,
    /// C only: a name that is also another thing's (see `cClash`)
    c_clash: Clash,
    bad_menu: menus.Problem,

    pub fn format(self: Problem, writer: *std.Io.Writer) std.Io.Writer.Error!void {
        switch (self) {
            .bad_name => |name| try writer.print("\"{s}\" cannot be a name in C and Zig", .{name}),
            .duplicate_name => |name| try writer.print("two controls are named \"{s}\"", .{name}),
            .no_such_event => |e| try writer.print("control \"{s}\" has no event \"{t}\"", .{ e.control, e.event }),
            .no_such_flag => |f| try writer.print("control \"{s}\" cannot be \"{t}\"", .{ f.control, f.flag }),
            .no_alignment => |name| try writer.print("control \"{s}\" has no alignment", .{name}),
            .places_itself => |name| try writer.print("control \"{s}\" places itself, with no anchor or dock", .{name}),
            .mixed_handler => |name| try writer.print("function \"{s}\" handles events whose handlers take or give different things", .{name}),
            .no_pages => |name| try writer.print("control \"{s}\" is not a tab control and has no pages", .{name}),
            .on_page => |name| try writer.print("control \"{s}\" cannot be on a page of a tab control", .{name}),
            .bad_page => |name| try writer.print("control \"{s}\" is on no page of a tab control", .{name}),
            .page_loop => |name| try writer.print("tab control \"{s}\" is on a page of itself, or of a tab control on its pages", .{name}),
            .no_range => |name| try writer.print("control \"{s}\" holds no value in a range", .{name}),
            .bad_range => |name| try writer.print("control \"{s}\" needs a maximum above its minimum, and its value between them", .{name}),
            .bad_text => |name| if (name.len == 0)
                try writer.writeAll("the title is not UTF-8")
            else
                try writer.print("the text of \"{s}\" is not UTF-8", .{name}),
            .bad_icon => try writer.print("the icon is not the path of an .ico file relative to the form's file, of {d} characters at most, without a quote or a colon", .{resource_paths.max_path}),
            .no_image => |name| try writer.print("control \"{s}\" shows no image", .{name}),
            .bad_image => |name| try writer.print("the image of \"{s}\" is not the path of an .ico or .bmp file relative to the form's file, of {d} characters at most, without a quote or a colon", .{ name, resource_paths.max_path }),
            .too_many_controls => try writer.print("more than {d} controls", .{max_controls}),
            .bad_tab_order => try writer.writeAll("the tab order does not name each control once"),
            .c_clash => |c| try c.with.say(writer, c.name),
            .bad_menu => |m| try m.fault.say(writer, m.index),
        }
    }
};

/// What else a name is in C, where a control's name and a function's share
/// one namespace with the names the form's files and the standard header declare
pub const ClashWith = enum {
    /// a control's name and a function's
    function,
    /// the form's count (the prefix and `COUNT`)
    count,
    /// a name the form's files declare: its table, its description, its header's guard
    declared,
    /// a name of the standard header, riptide_form.h
    standard,

    pub fn say(self: ClashWith, writer: *std.Io.Writer, name: []const u8) std.Io.Writer.Error!void {
        switch (self) {
            .function => try writer.print("\"{s}\" names both a control and a function, which C does not tell apart", .{name}),
            .count => try writer.print("\"{s}\" is the name of the form's count in C", .{name}),
            .declared => try writer.print("\"{s}\" is a name the form's files declare in C", .{name}),
            .standard => try writer.print("\"{s}\" is a name of the standard file riptide_form.h", .{name}),
        }
    }
};

/// A name that is two things in C: the control at `control` has it, as its
/// name or a handler's, or the form's own handler does when `control` is null
pub const Clash = struct {
    control: ?usize,
    name: []const u8,
    with: ClashWith,
};

/// The names besides its controls' and handlers' that a C form's files and
/// the standard header declare (see `cClash`)
pub const CNames = struct {
    /// The form's table, its description and its header's guard
    own: []const []const u8 = &.{},
    standard: []const []const u8 = &.{},
};

/// What keeps the form from being written as C besides `problem`: a name
/// of a control or a handler that is also another thing (`ClashWith`). The
/// C compiler reports other clashes, with the C library's names or Windows's.
pub fn cClash(form: *const Form, names: CNames) ?Clash {
    for (form.controls, 0..) |*control, i| {
        // a name a function also has is found from the function's side
        if (form.cClashOf(names, control.name, .name)) |with| return .{ .control = i, .name = control.name, .with = with };
        for (control.handlers.values) |function| {
            if (function.len == 0) continue;
            if (form.cClashOf(names, function, .function)) |with| return .{ .control = i, .name = function, .with = with };
        }
    }
    for (form.handlers.values) |function| {
        if (function.len == 0) continue;
        if (form.cClashOf(names, function, .function)) |with| return .{ .control = form.find(function), .name = function, .with = with };
    }
    for (form.menu) |item| {
        if (item.click.len == 0) continue;
        if (form.cClashOf(names, item.click, .function)) |with| return .{ .control = form.find(item.click), .name = item.click, .with = with };
    }
    return null;
}

/// What else `name` would be in C, given to a control or to a function in
/// `form`; `.name` is a control's, leaving out the functions that have it
pub fn cClashOf(form: *const Form, names: CNames, name: []const u8, as: enum { control, name, function }) ?ClashWith {
    for (names.own) |n| if (std.mem.eql(u8, n, name)) return .declared;
    for (names.standard) |n| if (std.mem.eql(u8, n, name)) return .standard;
    if (as == .function) return if (form.find(name) != null) .function else null;
    if (form.prefix.len != 0 and std.mem.startsWith(u8, name, form.prefix) and std.mem.eql(u8, name[form.prefix.len..], "COUNT")) return .count;
    if (as == .name) return null;
    for (form.handlers.values) |function| if (std.mem.eql(u8, function, name)) return .function;
    for (form.menu) |item| if (std.mem.eql(u8, item.click, name)) return .function;
    for (form.controls) |*control| {
        for (control.handlers.values) |function| if (std.mem.eql(u8, function, name)) return .function;
    }
    return null;
}

/// The first thing that keeps the form from being written as code, or null
pub fn problem(form: *const Form) ?Problem {
    if (!std.unicode.utf8ValidateSlice(form.title)) return .{ .bad_text = "" };
    if (form.icon.len != 0 and !resource_paths.isPath(form.icon, .icon)) return .bad_icon;
    if (form.controls.len > max_controls) return .too_many_controls;
    for (form.handlers.values) |function| {
        if (function.len != 0 and !isName(function)) return .{ .bad_name = function };
    }
    for (form.controls, 0..) |*control, i| {
        if (controlProblem(control)) |p| return p;
        if (form.pageProblem(i)) |p| return p;
        for (form.controls[0..i]) |*earlier| {
            if (std.mem.eql(u8, earlier.name, control.name)) return .{ .duplicate_name = control.name };
        }
    }
    if (form.tab_order) |ids| {
        if (!isOrder(form.controls, ids)) return .bad_tab_order;
    }
    for (form.menu) |item| {
        if (item.click.len != 0 and !isName(item.click)) return .{ .bad_name = item.click };
    }
    if (menus.problem(form.menu)) |p| return .{ .bad_menu = p };
    var uses = form.handlerUses();
    while (uses.next()) |use| {
        const first = form.signatureOf(use.name) orelse continue;
        if (first != use.signature) return .{ .mixed_handler = use.name };
    }
    return null;
}

/// A function the form names for an event, and what the event's handlers take and give
pub const HandlerUse = struct { name: []const u8, signature: kinds.Signature };

/// The functions the form names: its own events', each control's, then
/// its menu's; none empty
pub const HandlerUses = struct {
    form: *const Form,
    /// 0 for the form's own, then 1 + the control's index, then the menu's
    owner: usize = 0,
    at: usize = 0,

    pub fn next(self: *HandlerUses) ?HandlerUse {
        while (true) {
            const use = self.step() orelse return null;
            if (use.name.len != 0) return use;
        }
    }

    fn step(self: *HandlerUses) ?HandlerUse {
        const form = self.form;
        while (true) {
            if (self.owner == 0) {
                const events = std.enums.values(kinds.FormEvent);
                if (self.at < events.len) {
                    self.at += 1;
                    return .{ .name = form.handlers.get(events[self.at - 1]), .signature = events[self.at - 1].signature() };
                }
            } else if (self.owner <= form.controls.len) {
                const events = std.enums.values(kinds.Event);
                if (self.at < events.len) {
                    self.at += 1;
                    return .{ .name = form.controls[self.owner - 1].handlers.get(events[self.at - 1]), .signature = events[self.at - 1].signature() };
                }
            } else {
                if (self.at >= form.menu.len) return null;
                self.at += 1;
                return .{ .name = form.menu[self.at - 1].click, .signature = .plain };
            }
            self.owner += 1;
            self.at = 0;
        }
    }
};

pub fn handlerUses(form: *const Form) HandlerUses {
    return .{ .form = form };
}

/// What the handlers take and give of the first event `function` handles, if it handles one
pub fn signatureOf(form: *const Form, function: []const u8) ?kinds.Signature {
    var uses = form.handlerUses();
    while (uses.next()) |use| {
        if (std.mem.eql(u8, use.name, function)) return use.signature;
    }
    return null;
}

/// The first thing wrong with the control alone, or null
pub fn controlProblem(control: *const Control) ?Problem {
    if (!isName(control.name)) return .{ .bad_name = control.name };
    if (!std.unicode.utf8ValidateSlice(control.text)) return .{ .bad_text = control.name };
    const info = control.kind.info();
    if (control.image.len != 0) {
        if (!info.shows_image) return .{ .no_image = control.name };
        if (!resource_paths.isImage(control.image)) return .{ .bad_image = control.name };
    }
    for (std.enums.values(kinds.Event)) |event| {
        const function = control.handlers.get(event);
        if (function.len == 0) continue;
        if (!isName(function)) return .{ .bad_name = function };
        if (!info.has(event)) return .{ .no_such_event = .{ .control = control.name, .event = event } };
    }
    var flags = control.flags.iterator();
    while (flags.next()) |flag| {
        if (!info.hasFlag(flag)) return .{ .no_such_flag = .{ .control = control.name, .flag = flag } };
    }
    if (control.alignment != .left and !info.aligns) return .{ .no_alignment = control.name };
    if (info.bottom and (!control.anchor.isDefault() or control.dock != .none)) return .{ .places_itself = control.name };
    if (control.kind != .tabs and control.pages.len != 0) return .{ .no_pages = control.name };
    for (control.pages) |page| if (!std.unicode.utf8ValidateSlice(page)) return .{ .bad_text = control.name };
    if (info.bottom and (control.page != 0 or control.tab.len != 0)) return .{ .on_page = control.name };
    if (!info.ranged and (control.minimum != 0 or control.maximum != 100 or control.value != 0)) return .{ .no_range = control.name };
    if (control.maximum <= control.minimum or control.value < control.minimum or control.value > control.maximum) return .{ .bad_range = control.name };
    return null;
}

/// What is wrong with the page the control at `index` is on, if anything:
/// its tab control has that page, and is on no page of the control
pub fn pageProblem(form: *const Form, index: usize) ?Problem {
    const control = &form.controls[index];
    if (control.page == 0 and control.tab.len == 0) return null;
    const at = form.find(control.tab) orelse return .{ .bad_page = control.name };
    const tab = &form.controls[at];
    if (control.page == 0 or tab.kind != .tabs or control.page > tab.pages.len) return .{ .bad_page = control.name };
    if (control.kind == .tabs and pages.looped(form.controls, index)) return .{ .page_loop = control.name };
    return null;
}

/// The index of the control named `name`
pub fn find(form: *const Form, name: []const u8) ?usize {
    for (form.controls, 0..) |*control, i| {
        if (std.mem.eql(u8, control.name, name)) return i;
    }
    return null;
}

/// Whether `a` and `b` say the same, whatever their controls' IDs and the
/// addresses of their strings
pub fn same(a: *const Form, b: *const Form) bool {
    if (!std.mem.eql(u8, a.title, b.title) or !std.mem.eql(u8, a.icon, b.icon) or a.width != b.width or a.height != b.height) return false;
    if (a.min_width != b.min_width or a.min_height != b.min_height) return false;
    for (a.handlers.values, b.handlers.values) |x, y| {
        if (!std.mem.eql(u8, x, y)) return false;
    }
    if (a.controls.len != b.controls.len) return false;
    for (a.controls, b.controls) |*x, *y| {
        if (!sameControl(x, y)) return false;
    }
    return sameTabOrder(a, b) and menus.same(a.menu, b.menu);
}

// whether the two tab orders name the same controls, by their names
fn sameTabOrder(a: *const Form, b: *const Form) bool {
    const x = a.tab_order orelse return b.tab_order == null;
    const y = b.tab_order orelse return false;
    if (x.len != y.len) return false;
    for (x, y) |i, j| {
        const p = a.byId(i) orelse return false;
        const q = b.byId(j) orelse return false;
        if (!std.mem.eql(u8, p.name, q.name)) return false;
    }
    return true;
}

/// The control whose ID is `id`
pub fn byId(form: *const Form, id: u32) ?*const Control {
    for (form.controls) |*control| {
        if (control.id == id) return control;
    }
    return null;
}

/// Whether `ids` names each of `controls` once, by their IDs
pub fn isOrder(controls: []const Control, ids: []const u32) bool {
    if (ids.len != controls.len) return false;
    for (ids, 0..) |id, k| {
        for (ids[0..k]) |earlier| {
            if (earlier == id) return false;
        }
        for (controls) |*control| {
            if (control.id == id) break;
        } else return false;
    }
    return true;
}

/// Whether two controls say the same, whatever their IDs
pub fn sameControl(a: *const Control, b: *const Control) bool {
    if (a.kind != b.kind or a.x != b.x or a.y != b.y or a.width != b.width or a.height != b.height) return false;
    if (!std.mem.eql(u8, a.name, b.name) or !std.mem.eql(u8, a.text, b.text) or !std.mem.eql(u8, a.image, b.image)) return false;
    if (!a.flags.eql(b.flags) or a.alignment != b.alignment) return false;
    if (!std.meta.eql(a.anchor, b.anchor) or a.dock != b.dock) return false;
    if (!std.mem.eql(u8, a.tab, b.tab) or a.page != b.page or !samePages(a.pages, b.pages)) return false;
    if (a.minimum != b.minimum or a.maximum != b.maximum or a.value != b.value) return false;
    for (std.enums.values(kinds.Event)) |event| {
        if (!std.mem.eql(u8, a.handlers.get(event), b.handlers.get(event))) return false;
    }
    return true;
}

/// Whether two lists of pages have the same titles
pub fn samePages(a: []const []const u8, b: []const []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| if (!std.mem.eql(u8, x, y)) return false;
    return true;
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
