//! What `riptide ui` shows: its window frame, its views and its default
//! layout, on the interface layer (`src/ui`).

pub const build_commands = @import("build_commands.zig");
pub const commands = @import("commands.zig");
pub const debugger = @import("debugger/__root__.zig");
pub const default_bindings = @import("default_bindings.zig");
pub const default_layout = @import("default_layout.zig");
pub const views = @import("views.zig");
pub const font_settings = @import("font_settings.zig");
pub const language_servers = @import("language_servers.zig");
pub const Frame = @import("Frame.zig");
pub const project_commands = @import("project_commands.zig");
pub const problems = @import("problems.zig");
pub const projects = @import("projects.zig");
pub const unsaved = @import("unsaved.zig");
pub const user_file = @import("user_file.zig");

test {
    _ = @import("_test/frame.zig");
    _ = @import("_test/design_commands.zig");
    _ = @import("_test/designer.zig");
    _ = @import("_test/form_files.zig");
    _ = @import("_test/keys.zig");
    _ = @import("_test/palette.zig");
    _ = @import("_test/menus.zig");
    _ = @import("_test/menu_bar.zig");
    _ = @import("_test/focus_panel.zig");
    _ = @import("_test/user_file.zig");
    _ = @import("_test/themes.zig");
    _ = @import("_test/project_theme.zig");
    _ = @import("_test/tab_settings.zig");
    _ = @import("_test/documents.zig");
    _ = @import("_test/code_colors.zig");
    _ = @import("_test/query.zig");
    _ = @import("_test/text.zig");
    _ = @import("_test/close_tab.zig");
    _ = @import("_test/close_panel.zig");
    _ = @import("_test/folds.zig");
    _ = @import("_test/availability.zig");
    _ = @import("_test/files.zig");
    _ = @import("_test/palette_items.zig");
    _ = @import("_test/build.zig");
    _ = @import("_test/output.zig");
    _ = @import("_test/history.zig");
    _ = @import("_test/format.zig");
    _ = @import("_test/code_actions.zig");
    _ = @import("_test/file_actions.zig");
    _ = @import("_test/find_in_files.zig");
    _ = @import("_test/configurations.zig");
    _ = @import("_test/compile_command.zig");
    _ = @import("_test/new_project.zig");
    _ = @import("_test/tests_view.zig");
    _ = @import("_test/language_servers.zig");
    _ = @import("_test/assist.zig");
    _ = @import("_test/navigate.zig");
    _ = @import("_test/rename_form.zig");
    _ = @import("_test/event_handlers.zig");
    _ = @import("_test/server_log.zig");
    _ = @import("_test/line_commands.zig");
    _ = @import("_test/whitespace.zig");
    _ = @import("_test/changes.zig");
    _ = @import("_test/cursors.zig");
    _ = @import("_test/git_view.zig");
    _ = @import("debugger/__root__.zig");
}
