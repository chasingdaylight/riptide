//! The kinds of control a form can hold, and what the designer shows of each

const std = @import("std");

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
    progressbar,
    slider,
    datepicker,
    listview,
    treeview,
    tabs,
    statusbar,
    picture,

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
    /// The control was double-clicked
    double_click,
    /// The control took the keyboard focus
    got_focus,
    /// The control gave up the keyboard focus
    lost_focus,
    /// A key was pressed in the control, before the control acts on it; the
    /// handler takes the key's code and says whether it handled it
    key_down,
    /// A character was typed in the control; the handler takes it and says
    /// whether it handled it
    character,

    /// What its handler takes and gives back
    pub fn signature(event: Event) Signature {
        return switch (event) {
            .click, .change, .select, .double_click, .got_focus, .lost_focus => .plain,
            .key_down => .key,
            .character => .character,
        };
    }
};

/// What a form can tell the project
pub const FormEvent = enum {
    /// The form's controls were made, and the window is about to be shown
    load,
    /// The window's client area changed size while it was shown
    resize,
    /// The form is about to close; the handler says whether it may
    closing,

    /// What its handler takes and gives back
    pub fn signature(event: FormEvent) Signature {
        return switch (event) {
            .load, .resize => .plain,
            .closing => .close,
        };
    }
};

/// What a handler takes besides the form, and what it gives back
pub const Signature = enum {
    /// nothing, and nothing
    plain,
    /// nothing, and whether the form may close
    close,
    /// a key's code, and whether it handled the key
    key,
    /// a character, and whether it handled it
    character,
};

/// A setting a control may have besides its name, text, place and handlers;
/// each is off unless the control's row turns it on
pub const Flag = enum {
    /// Grayed, and takes no input
    disabled,
    /// Not shown until the project shows it
    hidden,
    /// A text box whose text cannot be edited
    read_only,
    /// A text box that shows dots for its text
    password,
    /// A text box of several lines
    multiline,
    /// The button that Enter presses
    default_button,
    /// A list that keeps its entries sorted
    sorted,
};

pub const Flags = std.EnumSet(Flag);

/// How a label lines up its text
pub const Alignment = enum { left, center, right };

/// The sides of the form a control keeps its distance to as the form is
/// resized, as Windows Forms has them. An axis with no side named keeps its
/// start (left, top), or with `none` its place in proportion; both sides
/// of an axis stretch the control along it.
pub const Anchor = struct {
    left: bool = false,
    top: bool = false,
    right: bool = false,
    bottom: bool = false,
    none: bool = false,

    /// The sides it keeps to
    pub const Sides = struct { left: bool, top: bool, right: bool, bottom: bool };

    pub fn sides(self: Anchor) Sides {
        return .{
            .left = self.left or (!self.right and !self.none),
            .top = self.top or (!self.bottom and !self.none),
            .right = self.right,
            .bottom = self.bottom,
        };
    }

    /// The shortest anchor that keeps to `s`: none named for left and top
    pub fn of(s: Sides) Anchor {
        const none = (!s.left and !s.right) or (!s.top and !s.bottom);
        return .{
            .left = s.left and (s.right or none),
            .top = s.top and (s.bottom or none),
            .right = s.right,
            .bottom = s.bottom,
            .none = none,
        };
    }

    pub fn isDefault(self: Anchor) bool {
        return std.meta.eql(self, Anchor{});
    }
};

/// The edge of the form a control sticks to, across it, or the room it
/// fills; docked controls take their room in the table's order
pub const Dock = enum { none, top, bottom, left, right, fill };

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
    /// Its flags besides `disabled` and `hidden`, which every kind has
    flags: []const Flag = &.{},
    /// Whether it lines up its text (`Alignment`)
    aligns: bool = false,
    /// Whether a new one shows its name as its text
    caption: bool = true,
    /// Whether it sits along the bottom of the form, across it, at its own
    /// height, wherever its row puts it (a status bar)
    bottom: bool = false,
    /// Whether it holds a value in a range (`minimum`, `maximum`, `value`)
    ranged: bool = false,
    /// Whether it shows an image its row names by its file (`image`)
    shows_image: bool = false,
    /// The size of a new control, in pixels at 96 DPI
    width: u16,
    height: u16,

    pub fn has(self: *const Info, event: Event) bool {
        for (self.events) |e| {
            if (e == event) return true;
        }
        return false;
    }

    pub fn hasFlag(self: *const Info, flag: Flag) bool {
        if (flag == .disabled or flag == .hidden) return true;
        return std.mem.findScalar(Flag, self.flags, flag) != null;
    }
};

const ws_disabled = 0x08000000;
pub const ws_tabstop = 0x00010000;
const ws_vscroll = 0x00200000;
const ws_clipsiblings = 0x04000000;
const ws_ex_clientedge = 0x00000200;

/// The window styles of a control of `kind` with `flags`, `alignment`, `text`
/// and `image`, besides WS_CHILD and WS_VISIBLE, as the standard files give them
pub fn style(kind: Kind, flags: Flags, alignment: Alignment, text: []const u8, image: []const u8) u32 {
    // every control clips its siblings, drawn in the order they are stacked
    var s = kind.info().style | ws_clipsiblings;
    if (flags.contains(.disabled)) s |= ws_disabled;
    switch (kind) {
        .label => s |= @backingInt(alignment),
        .textbox => {
            // ES_READONLY, ES_PASSWORD
            if (flags.contains(.read_only)) s |= 0x0800;
            if (flags.contains(.password)) s |= 0x0020;
            // ES_MULTILINE, ES_AUTOVSCROLL and ES_WANTRETURN, scrolling down instead of across
            if (flags.contains(.multiline)) s = (s & ~@as(u32, 0x0080)) | ws_vscroll | 0x0004 | 0x0040 | 0x1000;
        },
        .button => {
            // BS_DEFPUSHBUTTON
            if (flags.contains(.default_button)) s |= 0x0001;
            // an image alone: BS_ICON for an icon, BS_BITMAP for a bitmap
            if (text.len == 0 and image.len != 0) s |= if (isIcon(image)) 0x0040 else 0x0080;
        },
        // LBS_SORT, CBS_SORT
        .listbox => if (flags.contains(.sorted)) {
            s |= 0x0002;
        },
        .combobox => if (flags.contains(.sorted)) {
            s |= 0x0100;
        },
        // SS_ICON for an icon, SS_BITMAP for a bitmap
        .picture => s |= if (isIcon(image)) 0x0003 else 0x000E,
        else => {},
    }
    return s;
}

fn isIcon(image: []const u8) bool {
    return std.ascii.endsWithIgnoreCase(image, ".ico");
}

// in the order of Kind's tags
const table = [_]Info{
    .{ .label = "Label", .class = "STATIC", .style = 0, .events = &.{.double_click}, .aligns = true, .width = 100, .height = 20 },
    // BS_PUSHBUTTON
    .{ .label = "Button", .class = "BUTTON", .style = ws_tabstop, .events = &.{ .click, .got_focus, .lost_focus }, .flags = &.{.default_button}, .shows_image = true, .width = 88, .height = 26 },
    // BS_AUTOCHECKBOX
    .{ .label = "Check box", .class = "BUTTON", .style = ws_tabstop | 0x0003, .events = &.{ .click, .got_focus, .lost_focus }, .width = 120, .height = 20 },
    // BS_RADIOBUTTON: the form checks it, by its own groups (see `groups.zig`)
    .{ .label = "Radio button", .class = "BUTTON", .style = ws_tabstop | 0x0004, .events = &.{ .click, .got_focus, .lost_focus }, .width = 120, .height = 20 },
    // BS_GROUPBOX
    .{ .label = "Group box", .class = "BUTTON", .style = 0x0007, .width = 200, .height = 120 },
    // ES_AUTOHSCROLL
    .{ .label = "Text box", .caption = false, .class = "EDIT", .style = ws_tabstop | 0x0080, .ex_style = ws_ex_clientedge, .events = &.{ .change, .got_focus, .lost_focus, .key_down, .character }, .flags = &.{ .read_only, .password, .multiline }, .width = 160, .height = 23 },
    // LBS_NOTIFY, LBS_NOINTEGRALHEIGHT
    .{ .label = "List box", .caption = false, .class = "LISTBOX", .style = ws_tabstop | ws_vscroll | 0x0001 | 0x0100, .ex_style = ws_ex_clientedge, .events = &.{ .select, .double_click, .got_focus, .lost_focus }, .flags = &.{.sorted}, .width = 160, .height = 100 },
    // CBS_DROPDOWNLIST
    .{ .label = "Combo box", .caption = false, .class = "COMBOBOX", .style = ws_tabstop | ws_vscroll | 0x0003, .events = &.{ .select, .got_focus, .lost_focus }, .flags = &.{.sorted}, .width = 160, .height = 200 },
    // PROGRESS_CLASS, from the common controls
    .{ .label = "Progress bar", .caption = false, .class = "msctls_progress32", .style = 0, .ranged = true, .width = 160, .height = 20 },
    // TRACKBAR_CLASS, from the common controls
    .{ .label = "Slider", .caption = false, .class = "msctls_trackbar32", .style = ws_tabstop, .events = &.{.change}, .ranged = true, .width = 160, .height = 30 },
    // DATETIMEPICK_CLASS; its changes come as WM_NOTIFY
    .{ .label = "Date picker", .caption = false, .class = "SysDateTimePick32", .style = ws_tabstop, .events = &.{.change}, .width = 160, .height = 23 },
    // WC_LISTVIEW: LVS_REPORT, LVS_SINGLESEL, LVS_SHOWSELALWAYS
    .{ .label = "List view", .caption = false, .class = "SysListView32", .style = ws_tabstop | 0x0001 | 0x0004 | 0x0008, .ex_style = ws_ex_clientedge, .events = &.{ .select, .double_click }, .width = 240, .height = 120 },
    // WC_TREEVIEW: TVS_HASBUTTONS, TVS_HASLINES, TVS_LINESATROOT, TVS_SHOWSELALWAYS
    .{ .label = "Tree view", .caption = false, .class = "SysTreeView32", .style = ws_tabstop | 0x0001 | 0x0002 | 0x0004 | 0x0020, .ex_style = ws_ex_clientedge, .events = &.{ .select, .double_click }, .width = 160, .height = 160 },
    // WC_TABCONTROL; the controls on its pages are drawn over it
    .{ .label = "Tab control", .caption = false, .class = "SysTabControl32", .style = ws_tabstop, .events = &.{.select}, .width = 320, .height = 200 },
    // STATUSCLASSNAME
    .{ .label = "Status bar", .class = "msctls_statusbar32", .style = 0, .bottom = true, .width = 200, .height = 22 },
    // STATIC, SS_REALSIZECONTROL: the image fills the control
    .{ .label = "Picture", .caption = false, .class = "STATIC", .style = 0x0040, .shows_image = true, .width = 64, .height = 64 },
};
