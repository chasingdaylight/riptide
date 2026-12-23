//! The standard files: the code every form of a project uses, written into
//! the project once (`riptide init`). They are kept in `standard/` as real
//! source files, which `zig build examples` compiles as the examples' own.

const syntax = @import("syntax.zig");

/// A file to write into a project
pub const File = struct { name: []const u8, text: []const u8 };

const zig_files = [_]File{
    .{ .name = "riptide_form.zig", .text = @embedFile("standard/riptide_form.zig") },
};

const c_files = [_]File{
    .{ .name = "riptide_form.h", .text = @embedFile("standard/riptide_form.h") },
    .{ .name = "riptide_form.c", .text = @embedFile("standard/riptide_form.c") },
};

/// The manifest `riptide init` writes into a project that has none: the
/// controls' visual styles, and scaling by each monitor's DPI
pub const manifest: File = .{ .name = "app.manifest", .text = @embedFile("standard/app.manifest") };

/// The names riptide_form.h declares, which a C form's controls and
/// handlers may not have; a test checks them against the header
pub const c_names = [_][]const u8{
    "RIPTIDE_FORM_H",        "RiptideKind",           "RIPTIDE_LABEL",           "RIPTIDE_BUTTON",       "RIPTIDE_CHECKBOX",
    "RIPTIDE_RADIO",         "RIPTIDE_GROUPBOX",      "RIPTIDE_TEXTBOX",         "RIPTIDE_LISTBOX",      "RIPTIDE_COMBOBOX",
    "RIPTIDE_PROGRESSBAR",   "RIPTIDE_SLIDER",        "RIPTIDE_DATEPICKER",      "RIPTIDE_LISTVIEW",     "RIPTIDE_TREEVIEW",
    "RIPTIDE_TABS",          "RIPTIDE_STATUSBAR",     "RiptideAlignment",        "RIPTIDE_LEFT",         "RIPTIDE_CENTER",
    "RIPTIDE_RIGHT",         "RIPTIDE_ANCHOR_LEFT",   "RIPTIDE_ANCHOR_TOP",      "RIPTIDE_ANCHOR_RIGHT", "RIPTIDE_ANCHOR_BOTTOM",
    "RIPTIDE_ANCHOR_NONE",   "RiptideDock",           "RIPTIDE_DOCK_NONE",       "RIPTIDE_DOCK_TOP",     "RIPTIDE_DOCK_BOTTOM",
    "RIPTIDE_DOCK_LEFT",     "RIPTIDE_DOCK_RIGHT",    "RIPTIDE_DOCK_FILL",       "RiptideForm",          "RiptideHandler",
    "RiptideCloseHandler",   "RiptideKeyHandler",     "RiptideCharacterHandler", "RiptideControl",       "RiptideKey",
    "RIPTIDE_KEY_NONE",      "RIPTIDE_KEY_A",         "RIPTIDE_KEY_B",           "RIPTIDE_KEY_C",        "RIPTIDE_KEY_D",
    "RIPTIDE_KEY_E",         "RIPTIDE_KEY_F",         "RIPTIDE_KEY_G",           "RIPTIDE_KEY_H",        "RIPTIDE_KEY_I",
    "RIPTIDE_KEY_J",         "RIPTIDE_KEY_K",         "RIPTIDE_KEY_L",           "RIPTIDE_KEY_M",        "RIPTIDE_KEY_N",
    "RIPTIDE_KEY_O",         "RIPTIDE_KEY_P",         "RIPTIDE_KEY_Q",           "RIPTIDE_KEY_R",        "RIPTIDE_KEY_S",
    "RIPTIDE_KEY_T",         "RIPTIDE_KEY_U",         "RIPTIDE_KEY_V",           "RIPTIDE_KEY_W",        "RIPTIDE_KEY_X",
    "RIPTIDE_KEY_Y",         "RIPTIDE_KEY_Z",         "RIPTIDE_KEY_D0",          "RIPTIDE_KEY_D1",       "RIPTIDE_KEY_D2",
    "RIPTIDE_KEY_D3",        "RIPTIDE_KEY_D4",        "RIPTIDE_KEY_D5",          "RIPTIDE_KEY_D6",       "RIPTIDE_KEY_D7",
    "RIPTIDE_KEY_D8",        "RIPTIDE_KEY_D9",        "RIPTIDE_KEY_F1",          "RIPTIDE_KEY_F2",       "RIPTIDE_KEY_F3",
    "RIPTIDE_KEY_F4",        "RIPTIDE_KEY_F5",        "RIPTIDE_KEY_F6",          "RIPTIDE_KEY_F7",       "RIPTIDE_KEY_F8",
    "RIPTIDE_KEY_F9",        "RIPTIDE_KEY_F10",       "RIPTIDE_KEY_F11",         "RIPTIDE_KEY_F12",      "RIPTIDE_KEY_F13",
    "RIPTIDE_KEY_F14",       "RIPTIDE_KEY_F15",       "RIPTIDE_KEY_F16",         "RIPTIDE_KEY_F17",      "RIPTIDE_KEY_F18",
    "RIPTIDE_KEY_F19",       "RIPTIDE_KEY_F20",       "RIPTIDE_KEY_F21",         "RIPTIDE_KEY_F22",      "RIPTIDE_KEY_F23",
    "RIPTIDE_KEY_F24",       "RIPTIDE_KEY_INSERT",    "RIPTIDE_KEY_DELETE",      "RIPTIDE_KEY_HOME",     "RIPTIDE_KEY_END",
    "RIPTIDE_KEY_PAGE_UP",   "RIPTIDE_KEY_PAGE_DOWN", "RIPTIDE_KEY_LEFT",        "RIPTIDE_KEY_UP",       "RIPTIDE_KEY_RIGHT",
    "RIPTIDE_KEY_DOWN",      "RIPTIDE_KEY_SPACE",     "RIPTIDE_KEY_ENTER",       "RIPTIDE_KEY_ESCAPE",   "RIPTIDE_KEY_BACKSPACE",
    "RIPTIDE_KEY_TAB",       "RIPTIDE_KEY_PLUS",      "RIPTIDE_KEY_MINUS",       "RIPTIDE_KEY_COMMA",    "RIPTIDE_KEY_PERIOD",
    "RIPTIDE_KEY_COUNT",     "RiptideShortcut",       "RiptideMenuItem",         "RiptideFormDesc",      "riptide_create",
    "riptide_run",           "riptide_next_tab_stop", "riptide_show_modal",      "riptide_close",        "riptide_next_group_item",
    "riptide_resource_name", "RIPTIDE_PICTURE",       "riptide_mnemonic",
};

/// The standard files of `language`
pub fn files(language: syntax.Language) []const File {
    return switch (language) {
        .c => &c_files,
        .zig => &zig_files,
    };
}
