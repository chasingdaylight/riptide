//! The views of `riptide ui`: the files, the text editor, the designer, its
//! toolbox and its properties, the build's output, problems and tests,
//! what Find in Files found, the outline, a file's undo tree, the language servers' logs,
//! the project's git status and a file's diff, the debugger's watch,
//! locals, call stack, registers, memory and disassembly, the debug
//! info's globals, thread locals, types and procedures, a terminal, the
//! user's settings, the project's theme, the packages, what the agents
//! changed, a proposed edit and an agent's session.

const ui = @import("../ui/__root__.zig");
const designer_view = @import("designer_view.zig");
const files_view = @import("files_view.zig");
const git_diff_view = @import("git_diff_view.zig");
const git_view = @import("git_view.zig");
const find_view = @import("find_view.zig");
const output_view = @import("output_view.zig");
const problems_view = @import("problems_view.zig");
const properties_view = @import("properties_view.zig");
const server_log = @import("server_log.zig");
const symbols_view = @import("symbols_view.zig");
const tests_view = @import("tests_view.zig");
const text_settings = @import("text_settings.zig");
const terminal_view = @import("terminal_view.zig");
const text_view = @import("text_view.zig");
const toolbox_view = @import("toolbox_view.zig");
const undo_tree_view = @import("undo_tree_view.zig");
const user_settings_view = @import("user_settings_view.zig");
const watch_views = @import("debugger/watch/views.zig");
const memory_view = @import("debugger/memory/view.zig");
const packages_view = @import("packages_view.zig");
const sessions_view = @import("sessions_view.zig");
const disasm_view = @import("debugger/disasm/view.zig");
const disasm_settings = @import("debugger/disasm/settings.zig");
const agent_changes_view = @import("agents/changes_view.zig");
const proposal_view = @import("agents/proposal_view.zig");
const agent_view = @import("agents/acp/view.zig");
const memory_settings = @import("debugger/memory/settings.zig");

const Rule = ui.panels.View.Rule;

pub const rules = [_]Rule{
    .{ .name = "files", .title = "Files", .icon = .folder_closed_filled, .build = files_view.build },
    .{ .name = text_view.name, .title = "Text", .icon = .file_outline, .build = text_view.build, .tab_title = text_view.title, .settings = text_settings.settings },
    .{ .name = designer_view.name, .title = "Designer", .icon = .window, .build = designer_view.build, .tab_title = designer_view.title },
    .{ .name = toolbox_view.name, .title = "Toolbox", .icon = .tools, .build = toolbox_view.build },
    .{ .name = properties_view.name, .title = "Properties", .icon = .property, .build = properties_view.build },
    .{ .name = symbols_view.name, .title = "Symbols", .icon = .symbol, .build = symbols_view.build },
    .{ .name = undo_tree_view.name, .title = "Undo Tree", .icon = .history, .build = undo_tree_view.build },
    .{ .name = output_view.name, .title = "Output", .icon = .list, .build = output_view.build },
    .{ .name = problems_view.name, .title = "Problems", .icon = .warning_small, .build = problems_view.build },
    .{ .name = find_view.name, .title = "Find Results", .icon = .find, .build = find_view.build },
    .{ .name = tests_view.name, .title = "Tests", .icon = .beaker, .build = tests_view.build },
    .{ .name = git_view.name, .title = "Git", .icon = .source_control, .build = git_view.build },
    .{ .name = git_diff_view.name, .title = "Git Diff", .icon = .diff, .build = git_diff_view.build, .tab_title = git_diff_view.title },
    .{ .name = server_log.zig_name, .title = "Zig Server Log", .icon = .list, .build = server_log.buildZig },
    .{ .name = server_log.c_name, .title = "C Server Log", .icon = .list, .build = server_log.buildC },
    .{ .name = watch_views.watch_name, .title = "Watch", .icon = .binoculars, .build = watch_views.buildWatch },
    .{ .name = watch_views.locals_name, .title = "Locals", .icon = .binoculars, .build = watch_views.buildLocals },
    .{ .name = watch_views.call_stack_name, .title = "Call Stack", .icon = .thread, .build = watch_views.buildCallStack },
    .{ .name = watch_views.registers_name, .title = "Registers", .icon = .binoculars, .build = watch_views.buildRegisters },
    .{ .name = watch_views.threads_name, .title = "Threads", .icon = .threads, .build = watch_views.buildThreads },
    .{ .name = watch_views.processes_name, .title = "Processes", .icon = .scheduler, .build = watch_views.buildProcesses },
    .{ .name = watch_views.modules_name, .title = "Modules", .icon = .module, .build = watch_views.buildModules },
    .{ .name = watch_views.breakpoints_name, .title = "Breakpoints", .icon = .circle_filled, .build = watch_views.buildBreakpoints },
    .{ .name = watch_views.targets_name, .title = "Targets", .icon = .target, .build = watch_views.buildTargets },
    .{ .name = watch_views.file_path_maps_name, .title = "File Path Maps", .icon = .file_outline, .build = watch_views.buildFilePathMaps },
    .{ .name = memory_view.name, .title = "Memory", .icon = .grid, .build = memory_view.build, .settings = memory_settings.rows },
    .{ .name = disasm_view.name, .title = "Disassembly", .icon = .glasses, .build = disasm_view.build, .settings = disasm_settings.settings },
    .{ .name = watch_views.globals_name, .title = "Globals", .icon = .binoculars, .build = watch_views.buildGlobals },
    .{ .name = watch_views.thread_locals_name, .title = "Thread Locals", .icon = .binoculars, .build = watch_views.buildThreadLocals },
    .{ .name = watch_views.types_name, .title = "Types", .icon = .binoculars, .build = watch_views.buildTypes },
    .{ .name = watch_views.procedures_name, .title = "Procedures", .icon = .binoculars, .build = watch_views.buildProcedures },
    .{ .name = user_settings_view.name, .title = "User Settings", .icon = .gear, .build = user_settings_view.build },
    .{ .name = user_settings_view.project_name, .title = "Project Settings", .icon = .gear, .build = user_settings_view.buildProject },
    .{ .name = terminal_view.name, .title = "Terminal", .icon = .terminal, .build = terminal_view.build, .tab_title = terminal_view.title },
    .{ .name = packages_view.name, .title = "Packages", .icon = .package, .build = packages_view.build },
    .{ .name = sessions_view.name, .title = "Sessions", .icon = .history, .build = sessions_view.build },
    .{ .name = agent_changes_view.name, .title = "Agent Changes", .icon = .diff, .build = agent_changes_view.build },
    .{ .name = proposal_view.name, .title = "Proposed Edit", .icon = .diff, .build = proposal_view.build, .tab_title = proposal_view.title },
    .{ .name = agent_view.name, .title = "Agent", .icon = .terminal, .build = agent_view.build, .tab_title = agent_view.title },
    .{ .name = terminal_view.command_name, .title = "Agent Command", .icon = .terminal, .build = terminal_view.build, .tab_title = terminal_view.commandTitle },
};
