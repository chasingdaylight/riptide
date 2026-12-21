//! The kinds of control a form can hold, and what the designer shows of each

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

/// What a kind of control is
pub const Info = struct {
    /// Its name in the toolbox
    label: []const u8,
    /// The window class the designer shows it with
    class: []const u8,
    /// Its window styles besides WS_CHILD and WS_VISIBLE, as the standard files give them
    style: u32,
    ex_style: u32 = 0,
    events: []const Event = &.{},
    /// The size of a new control, in pixels at 96 DPI
    width: u16,
    height: u16,

    pub fn has(self: *const Info, event: Event) bool {
        for (self.events) |e| {
            if (e == event) return true;
        }
        return false;
    }
};

const ws_tabstop = 0x00010000;
const ws_vscroll = 0x00200000;
const ws_ex_clientedge = 0x00000200;

// in the order of Kind's tags
const table = [_]Info{
    .{ .label = "Label", .class = "STATIC", .style = 0, .width = 100, .height = 20 },
    // BS_PUSHBUTTON
    .{ .label = "Button", .class = "BUTTON", .style = ws_tabstop, .events = &.{.click}, .width = 88, .height = 26 },
    // BS_AUTOCHECKBOX
    .{ .label = "Check box", .class = "BUTTON", .style = ws_tabstop | 0x0003, .events = &.{.click}, .width = 120, .height = 20 },
    // BS_AUTORADIOBUTTON
    .{ .label = "Radio button", .class = "BUTTON", .style = ws_tabstop | 0x0009, .events = &.{.click}, .width = 120, .height = 20 },
    // BS_GROUPBOX
    .{ .label = "Group box", .class = "BUTTON", .style = 0x0007, .width = 200, .height = 120 },
    // ES_AUTOHSCROLL
    .{ .label = "Text box", .class = "EDIT", .style = ws_tabstop | 0x0080, .ex_style = ws_ex_clientedge, .events = &.{.change}, .width = 160, .height = 23 },
    // LBS_NOTIFY, LBS_NOINTEGRALHEIGHT
    .{ .label = "List box", .class = "LISTBOX", .style = ws_tabstop | ws_vscroll | 0x0001 | 0x0100, .ex_style = ws_ex_clientedge, .events = &.{.select}, .width = 160, .height = 100 },
    // CBS_DROPDOWNLIST
    .{ .label = "Combo box", .class = "COMBOBOX", .style = ws_tabstop | ws_vscroll | 0x0003, .events = &.{.select}, .width = 160, .height = 200 },
};
