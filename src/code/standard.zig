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

/// The names riptide_form.h declares, which a C form's controls and
/// handlers may not have; a test checks them against the header
pub const c_names = [_][]const u8{
    "RIPTIDE_FORM_H",      "RiptideKind",      "RIPTIDE_LABEL",         "RIPTIDE_BUTTON",   "RIPTIDE_CHECKBOX",
    "RIPTIDE_RADIO",       "RIPTIDE_GROUPBOX", "RIPTIDE_TEXTBOX",       "RIPTIDE_LISTBOX",  "RIPTIDE_COMBOBOX",
    "RIPTIDE_PROGRESSBAR", "RIPTIDE_SLIDER",   "RIPTIDE_DATEPICKER",    "RIPTIDE_LISTVIEW", "RIPTIDE_TREEVIEW",
    "RIPTIDE_STATUSBAR",   "RiptideAlignment", "RIPTIDE_LEFT",          "RIPTIDE_CENTER",   "RIPTIDE_RIGHT",
    "RiptideForm",         "RiptideHandler",   "RiptideControl",        "RiptideMenuItem",  "RiptideFormDesc",
    "riptide_create",      "riptide_run",      "riptide_next_tab_stop",
};

/// The standard files of `language`
pub fn files(language: syntax.Language) []const File {
    return switch (language) {
        .c => &c_files,
        .zig => &zig_files,
    };
}
