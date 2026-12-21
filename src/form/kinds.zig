//! The kinds of control a form can hold, and what each is in Win32

/// A kind of control
pub const Kind = enum {
    label,
    button,
    checkbox,
    radio,
    groupbox,
    textbox,
    listbox,
    combobox,

    pub fn info(kind: Kind) *const Info {
        return &table[@backingInt(kind)];
    }
};

/// What a control can tell its form
pub const Event = enum {
    /// The control was clicked
    click,
    /// The control's text changed
    change,
    /// Another entry was selected
    select,
};

/// A window style, by its name in the Windows headers
pub const Style = struct {
    name: []const u8,
    value: u32,
};

/// How a control tells its form of an event: the code of a WM_COMMAND notification
pub const Notification = struct {
    event: Event,
    /// Its name in the Windows headers
    name: []const u8,
    code: u16,
};

/// What a kind of control is in Win32
pub const Info = struct {
    /// Its name in the toolbox
    label: []const u8,
    /// The window class
    class: []const u8,
    /// Styles besides WS_CHILD and WS_VISIBLE
    styles: []const Style,
    ex_styles: []const Style = &.{},
    notifications: []const Notification = &.{},
    /// The size of a new control, in pixels at 96 DPI
    width: u16,
    height: u16,

    /// The notification that carries `event`, or null when this kind has no such event
    pub fn notification(self: *const Info, event: Event) ?*const Notification {
        for (self.notifications) |*n| {
            if (n.event == event) return n;
        }
        return null;
    }
};

pub const ws_child: Style = .{ .name = "WS_CHILD", .value = 0x40000000 };
pub const ws_visible: Style = .{ .name = "WS_VISIBLE", .value = 0x10000000 };
const ws_tabstop: Style = .{ .name = "WS_TABSTOP", .value = 0x00010000 };
const ws_vscroll: Style = .{ .name = "WS_VSCROLL", .value = 0x00200000 };
const ws_ex_clientedge: Style = .{ .name = "WS_EX_CLIENTEDGE", .value = 0x00000200 };

const bn_clicked: Notification = .{ .event = .click, .name = "BN_CLICKED", .code = 0 };

// in the order of Kind's tags
const table = [_]Info{
    .{
        .label = "Label",
        .class = "STATIC",
        .styles = &.{.{ .name = "SS_LEFT", .value = 0x0000 }},
        .width = 100,
        .height = 20,
    },
    .{
        .label = "Button",
        .class = "BUTTON",
        .styles = &.{ ws_tabstop, .{ .name = "BS_PUSHBUTTON", .value = 0x0000 } },
        .notifications = &.{bn_clicked},
        .width = 88,
        .height = 26,
    },
    .{
        .label = "Check box",
        .class = "BUTTON",
        .styles = &.{ ws_tabstop, .{ .name = "BS_AUTOCHECKBOX", .value = 0x0003 } },
        .notifications = &.{bn_clicked},
        .width = 120,
        .height = 20,
    },
    .{
        .label = "Radio button",
        .class = "BUTTON",
        .styles = &.{ ws_tabstop, .{ .name = "BS_AUTORADIOBUTTON", .value = 0x0009 } },
        .notifications = &.{bn_clicked},
        .width = 120,
        .height = 20,
    },
    .{
        .label = "Group box",
        .class = "BUTTON",
        .styles = &.{.{ .name = "BS_GROUPBOX", .value = 0x0007 }},
        .width = 200,
        .height = 120,
    },
    .{
        .label = "Text box",
        .class = "EDIT",
        .styles = &.{ ws_tabstop, .{ .name = "ES_AUTOHSCROLL", .value = 0x0080 } },
        .ex_styles = &.{ws_ex_clientedge},
        .notifications = &.{.{ .event = .change, .name = "EN_CHANGE", .code = 0x0300 }},
        .width = 160,
        .height = 23,
    },
    .{
        .label = "List box",
        .class = "LISTBOX",
        .styles = &.{
            ws_tabstop,
            ws_vscroll,
            .{ .name = "LBS_NOTIFY", .value = 0x0001 },
            .{ .name = "LBS_NOINTEGRALHEIGHT", .value = 0x0100 },
        },
        .ex_styles = &.{ws_ex_clientedge},
        .notifications = &.{.{ .event = .select, .name = "LBN_SELCHANGE", .code = 1 }},
        .width = 160,
        .height = 100,
    },
    .{
        .label = "Combo box",
        .class = "COMBOBOX",
        .styles = &.{ ws_tabstop, ws_vscroll, .{ .name = "CBS_DROPDOWNLIST", .value = 0x0003 } },
        .notifications = &.{.{ .event = .select, .name = "CBN_SELCHANGE", .code = 1 }},
        .width = 160,
        .height = 200,
    },
};
