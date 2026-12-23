//! The basic widgets, built of the core's boxes: labels, buttons, dividers,
//! the line edit, images, expanders and sort headers, floating panes,
//! scroll bars, scroll lists, tables and color pickers, and the toggle
//! switch. A port of the RAD Debugger's `src/ui/ui_basic_widgets.h` and
//! `ui_basic_widgets.c` (the toggle switch is from `rd_cell`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.
//! Each widget is a function of the core's `State`; the rows and columns
//! are the core's (`State.rowBegin` and the like). What the reference
//! keeps in thread-local variables between a begin and its end is a value
//! the begin returns.

const basic = @import("basic.zig");
const color_picker = @import("color_picker.zig");
const color_tooltip = @import("color_tooltip.zig");
const image_mod = @import("image.zig");
const line_edit = @import("line_edit.zig");
const pane = @import("pane.zig");
const scroll_bar = @import("scroll_bar.zig");
const scroll_list = @import("scroll_list.zig");
const special = @import("special.zig");
const table = @import("table.zig");
const toggle_switch = @import("toggle_switch.zig");
const floating = @import("floating.zig");

pub const divider = basic.divider;
pub const label = basic.label;
pub const labelMultiline = basic.labelMultiline;
pub const button = basic.button;
pub const hoverLabel = basic.hoverLabel;

pub const Edit = line_edit.Edit;
pub const lineEdit = line_edit.lineEdit;
pub const lineEditFocused = line_edit.lineEditFocused;
pub const beginEdit = line_edit.beginEdit;

pub const image = image_mod.image;

pub const expander = special.expander;
pub const sortHeader = special.sortHeader;

pub const paneBegin = pane.paneBegin;
pub const paneEnd = pane.paneEnd;

pub const floatingContainer = floating.container;
pub const floatingTextBox = floating.textBox;
pub const insideWindow = floating.insideWindow;

pub const scrollBar = scroll_bar.scrollBar;

pub const ScrollListFlags = scroll_list.Flags;
pub const ScrollListRowBlock = scroll_list.RowBlock;
pub const ScrollListPoint = scroll_list.Point;
pub const ScrollListParams = scroll_list.Params;
pub const ScrollList = scroll_list.ScrollList;
pub const scrollListBegin = scroll_list.scrollListBegin;
pub const scrollListRowFromItem = scroll_list.rowFromItem;
pub const scrollListItemFromRow = scroll_list.itemFromRow;

pub const Table = table.Table;
pub const tableBegin = table.tableBegin;

pub const toggleSwitch = toggle_switch.toggleSwitch;

pub const colorTooltip = color_tooltip.colorTooltip;
pub const satValPicker = color_picker.satValPicker;
pub const huePicker = color_picker.huePicker;
pub const alphaPicker = color_picker.alphaPicker;

test {
    _ = @import("_test/basic.zig");
    _ = @import("_test/line_edit.zig");
    _ = @import("_test/scroll.zig");
    _ = @import("_test/table.zig");
    _ = @import("_test/color.zig");
    _ = @import("_test/draw.zig");
    _ = @import("_test/toggle_switch.zig");
}
