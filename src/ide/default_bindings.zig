//! The key bindings `riptide ui` starts with: those of the RAD Debugger for
//! the commands it has, in that program's order, and the designer's.
//!
//! After `RD_DefaultBindingTable` (`src/raddbg/raddbg.mdesk`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const ui = @import("../ui/__root__.zig");

const Entry = ui.commands.KeyMap.Entry;
const Key = ui.core.wm.Key;
const Modifiers = ui.core.wm.Modifiers;
const m = ui.core.wm.modifier;

const ctrl = m.ctrl;
const shift = m.shift;
const alt = m.alt;

fn e(name: []const u8, key: Key, modifiers: Modifiers) Entry {
    return .{ .name = name, .binding = .{ .key = key, .modifiers = modifiers } };
}

pub const entries = [_]Entry{
    // font sizes
    e("inc_window_font_size", .equal, alt),
    e("dec_window_font_size", .minus, alt),
    // panel splitting
    e("new_panel_right", .p, ctrl),
    e("new_panel_down", .minus, ctrl),
    // focused panel changing
    e("next_panel", .comma, ctrl),
    e("prev_panel", .comma, ctrl | shift),
    e("focus_panel_right", .right, ctrl | alt),
    e("focus_panel_left", .left, ctrl | alt),
    // emanspeaks's (#385): up and down on Page Up and Page Down, as Ctrl+Alt+Up
    // and Down add cursors
    e("focus_panel_up", .page_up, ctrl | alt),
    e("focus_panel_down", .page_down, ctrl | alt),
    // panel removal
    e("close_panel", .p, ctrl | shift | alt),
    // panel tab
    e("next_tab", .page_down, ctrl),
    e("prev_tab", .page_up, ctrl),
    e("next_tab", .tab, ctrl),
    e("prev_tab", .tab, ctrl | shift),
    e("move_tab_right", .page_down, ctrl | shift),
    e("move_tab_left", .page_up, ctrl | shift),
    e("close_tab", .w, ctrl),
    e("tab_settings", .t, ctrl | alt),
    // meta controls
    e("accept", .@"return", 0),
    e("accept", .space, 0),
    e("cancel", .esc, 0),
    // directional movement and text controls
    e("move_left", .left, 0),
    e("move_right", .right, 0),
    e("move_up", .up, 0),
    e("move_down", .down, 0),
    e("move_left_select", .left, shift),
    e("move_right_select", .right, shift),
    e("move_up_select", .up, shift),
    e("move_down_select", .down, shift),
    e("move_left_chunk", .left, ctrl),
    e("move_right_chunk", .right, ctrl),
    e("move_up_chunk", .up, ctrl),
    e("move_down_chunk", .down, ctrl),
    e("move_up_page", .page_up, 0),
    e("move_down_page", .page_down, 0),
    e("move_up_whole", .home, ctrl),
    e("move_down_whole", .end, ctrl),
    e("move_left_chunk_select", .left, ctrl | shift),
    e("move_right_chunk_select", .right, ctrl | shift),
    e("move_up_chunk_select", .up, ctrl | shift),
    e("move_down_chunk_select", .down, ctrl | shift),
    e("move_up_page_select", .page_up, shift),
    e("move_down_page_select", .page_down, shift),
    e("move_up_whole_select", .home, ctrl | shift),
    e("move_down_whole_select", .end, ctrl | shift),
    e("move_home", .home, 0),
    e("move_end", .end, 0),
    e("move_home_select", .home, shift),
    e("move_end_select", .end, shift),
    e("select_all", .a, ctrl),
    e("delete_single", .delete, 0),
    e("delete_chunk", .delete, ctrl),
    e("backspace_single", .backspace, 0),
    e("backspace_chunk", .backspace, ctrl),
    e("copy", .c, ctrl),
    e("copy", .insert, ctrl),
    e("cut", .x, ctrl),
    e("paste", .v, ctrl),
    e("paste", .insert, shift),
    // undo and redo
    e("undo", .z, ctrl),
    e("redo", .y, ctrl),
    // files
    e("open", .o, ctrl),
    e("save", .s, ctrl),
    // projects
    e("open_project", .o, ctrl | shift),
    // the build's, as Visual Studio binds them (Ctrl+Break is Ctrl+Pause)
    e("build", .b, ctrl | shift),
    e("run_program", .f5, ctrl),
    e("stop_build", .pause, ctrl),
    e("next_problem", .f8, 0),
    e("prev_problem", .f8, shift),
    // the debugger's, as the reference binds them
    e("kill_all", .f5, shift),
    e("attach", .f6, shift),
    e("step_into_inst", .f11, alt),
    // as Visual Studio's Step Into Specific
    e("step_into_function", .f11, alt | shift),
    e("step_over_inst", .f10, alt),
    e("step_out", .f11, shift),
    e("halt", .x, ctrl | shift),
    e("halt", .pause, 0),
    e("run", .f5, 0),
    e("restart", .f5, ctrl | shift),
    e("step_into", .f11, 0),
    e("step_over", .f10, 0),
    e("toggle_breakpoint", .f9, 0),
    e("run_to_line", .f10, ctrl),
    e("set_next_statement", .f10, ctrl | shift),
    e("toggle_watch_expr_at_cursor", .w, alt),
    // the reference's Ctrl+D is Duplicate's here (#431)
    e("toggle_watch_expr_at_mouse", .w, alt | shift),
    e("goto_address", .g, alt),
    // the language server's, as Visual Studio binds them
    e("complete", .space, ctrl),
    e("signature_help", .space, ctrl | shift),
    e("goto_definition", .f12, 0),
    e("goto_declaration", .f12, ctrl),
    e("find_references", .f12, shift),
    e("rename_symbol", .f2, 0),
    e("goto_symbol", .t, ctrl),
    e("code_actions", .period, ctrl),
    // the places gone to, as the reference binds its focus history
    e("go_back", .left, alt),
    e("go_forward", .right, alt),
    // code navigation
    e("goto_line", .g, ctrl),
    e("search", .f, ctrl),
    e("search", .slash, 0),
    e("search_backwards", .r, ctrl),
    e("find_next", .f3, 0),
    e("find_prev", .f3, shift),
    e("replace", .h, ctrl),
    // across the project's files, as Visual Studio binds them
    e("find_in_files", .f, ctrl | shift),
    e("replace_in_files", .h, ctrl | shift),
    // secondary navigation
    e("move_next", .tab, 0),
    e("move_prev", .tab, shift),
    // command lister
    e("open_palette", .f1, 0),
    e("open_palette", .p, ctrl | shift),
    // the designer's, as Visual Studio binds them
    e("redo", .z, ctrl | shift),
    e("duplicate", .d, ctrl),
    e("view_code", .f7, 0),
    e("view_designer", .f7, shift),
    // the line commands, as Visual Studio binds them
    e("move_lines_up", .up, alt),
    e("move_lines_down", .down, alt),
    e("upper_case", .u, ctrl | shift),
    e("lower_case", .u, ctrl),
    // emanspeaks's (#300, #308): VS Code's, in place of the reference's focus_panel_up
    // and focus_panel_down (Ctrl+Alt+Up, Down; now on Page Up and Down), tab_bar_top and tab_bar_bottom
    // (Ctrl+Shift+Alt+Up, Down) and search_backwards's Ctrl+/
    e("toggle_comment", .slash, ctrl),
    e("add_cursor_above", .up, ctrl | alt),
    e("add_cursor_below", .down, ctrl | alt),
    e("column_select_up", .up, ctrl | shift | alt),
    e("column_select_down", .down, ctrl | shift | alt),
    e("column_select_left", .left, ctrl | shift | alt),
    e("column_select_right", .right, ctrl | shift | alt),
};
