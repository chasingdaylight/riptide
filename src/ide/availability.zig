//! Which commands of the Edit, Format and Build menus can run now, and
//! whether tab-order mode is on, for the menus and the palette: those that
//! have nothing to act on in the focused tab are unavailable, as the old
//! designer window grayed them (#160), and so are Stop Build while nothing
//! builds, the problems' commands while there is no error or warning, and
//! Clear Output while there is none (#204), the line and whitespace
//! commands outside a text tab (Duplicate in one copies the lines), and Go Back and Go Forward with no place
//! that way (#293), and the debugger's as `debugger/commands.zig` says
//! (#250); and Show Hidden and Ignored Files is checked while the
//! Files view shows them (#290). Other commands always can.

const std = @import("std");
const agents = @import("agents/__root__.zig");
const build_commands = @import("build_commands.zig");
const debugger_commands = @import("debugger/commands.zig");
const attach_commands = @import("debugger/attach.zig");
const crash_dump = @import("debugger/crash_dump.zig");
const breakpoint_commands = @import("debugger/breakpoint_commands.zig");
const path_map_commands = @import("debugger/path_map_commands.zig");
const target_commands = @import("debugger/target_commands.zig");
const design_commands = @import("design_commands.zig");
const designer_view = @import("designer_view.zig");
const file_actions = @import("file_actions.zig");
const files_view = @import("files_view.zig");
const find_in_files = @import("find_in_files.zig");
const git_blame = @import("git_blame.zig");
const line_commands = @import("line_commands.zig");
const cursor_commands = @import("cursor_commands.zig");
const whitespace = @import("whitespace.zig");
const properties_view = @import("properties_view.zig");
const tests_view = @import("tests_view.zig");
const ui = @import("../ui/__root__.zig");
const Design = @import("../designer/Design.zig");
const Frame = @import("Frame.zig");

const Availability = ui.commands.Availability;
const Status = Availability.Status;

/// The frame's availability; `frame` must not move.
pub fn of(frame: *Frame) Availability {
    return .{ .ctx = frame, .func = status };
}

/// The Edit menu's commands of the interface library, which reach the
/// view with the focus as events.
const Editing = enum { cut, copy, paste, delete_single, select_all };

fn status(ctx: *anyopaque, name: []const u8) Status {
    const frame: *Frame = @ptrCast(@alignCast(ctx));
    const id = ui.panels.commands.regsFromTree(frame.tree).tab;
    const kind = std.meta.stringToEnum(design_commands.Kind, name);
    const editing = std.meta.stringToEnum(Editing, name);
    const history = std.mem.eql(u8, name, "undo") or std.mem.eql(u8, name, "redo");
    if (std.meta.stringToEnum(build_commands.Kind, name)) |b| return buildStatus(frame, b);
    if (std.meta.stringToEnum(debugger_commands.Kind, name)) |k| return debugger_commands.status(frame, k);
    if (std.meta.stringToEnum(breakpoint_commands.Kind, name)) |k| return breakpoint_commands.status(frame, k);
    if (std.meta.stringToEnum(path_map_commands.Kind, name)) |k| return path_map_commands.status(frame, k);
    if (std.meta.stringToEnum(attach_commands.Kind, name)) |k| return attach_commands.status(frame, k);
    if (std.meta.stringToEnum(crash_dump.Kind, name)) |k| return crash_dump.status(frame, k);
    if (std.meta.stringToEnum(target_commands.Kind, name)) |t| return target_commands.status(frame, t);
    if (std.mem.eql(u8, name, "go_back")) return .{ .enabled = frame.history.canGoBack() };
    if (std.mem.eql(u8, name, "go_forward")) return .{ .enabled = frame.history.canGoForward() };
    if (std.mem.eql(u8, name, "older_text_state") or std.mem.eql(u8, name, "newer_text_state")) {
        const t = frame.textTab(id) orelse return .{ .enabled = false };
        const h = &(frame.documents.find(t.expr) orelse return .{ .enabled = false }).buf.history;
        return .{ .enabled = if (std.mem.eql(u8, name, "older_text_state")) h.currentId() != 0 else h.currentId() < h.last() };
    }
    if (std.mem.eql(u8, name, "toggle_blame")) {
        const t = frame.textTab(id) orelse return .{ .enabled = false };
        return .{ .checked = git_blame.shown(t) };
    }
    if (std.mem.eql(u8, name, agents.reference.spec.name)) return agents.reference.status(frame, id);
    if (std.meta.stringToEnum(agents.acp.commands.Kind, name)) |k| return agents.acp.commands.status(frame, k, id);
    if (std.mem.eql(u8, name, "new_agent_terminal")) {
        return .{ .enabled = frame.terminals.profiles.hasAgent() };
    }
    if (std.mem.eql(u8, name, "restart_terminal")) {
        const t = frame.terminals.of(id) orelse return .{ .enabled = false };
        return .{ .enabled = !t.running() };
    }
    if (std.mem.eql(u8, name, "toggle_ignored_files")) {
        const t = file_actions.filesTab(frame, id) orelse return .{ .checked = true };
        return .{ .checked = if (frame.panel_frame.states.find(files_view.TabState, t.id)) |st| st.show_ignored else true };
    }
    if (std.meta.stringToEnum(find_in_files.Kind, name)) |f| return findStatus(frame, f);
    // the line commands act on a text tab's file
    if (std.meta.stringToEnum(line_commands.Kind, name) != null or std.meta.stringToEnum(cursor_commands.Kind, name) != null or std.meta.stringToEnum(whitespace.Kind, name) != null) {
        const t = frame.textTab(id) orelse return .{ .enabled = false };
        return .{ .enabled = frame.documents.find(t.expr) != null };
    }
    const checkable: ?bool = if (kind == .tab_order) false else null;
    if (kind == null and editing == null and !history) return .{};
    if (history and properties_view.fieldEdited(frame, id)) return .{ .enabled = false };
    if (frame.textTab(id)) |t| {
        const d = frame.documents.find(t.expr) orelse return .{ .enabled = false, .checked = checkable };
        if (history) return .{ .enabled = if (std.mem.eql(u8, name, "undo")) d.buf.history.canUndo() else d.buf.history.canRedo() };
        if (editing == .paste) return .{ .enabled = frame.clipboard_has_text };
        return .{ .enabled = editing != null or kind == .view_designer or kind == .new_form or kind == .duplicate, .checked = checkable };
    }
    if (frame.commandDesign(id)) |d| {
        // the toolbox's and the properties' fields take the editing commands
        const own = if (frame.tree.tabFromId(id)) |t| std.mem.eql(u8, t.view, designer_view.name) else false;
        if (own or editing == null) return designStatus(frame, d, name, kind, editing);
    }
    // another view takes the editing commands as it will
    if (editing == .paste) return .{ .enabled = frame.clipboard_has_text };
    return .{ .enabled = editing != null or kind == .new_form, .checked = checkable };
}

fn designStatus(frame: *const Frame, d: *const Design, name: []const u8, kind: ?design_commands.Kind, editing: ?Editing) Status {
    const s = &d.session;
    if (kind == .tab_order) return .{ .enabled = !d.busy, .checked = d.tab_order };
    if (std.mem.eql(u8, name, "undo")) return .{ .enabled = !d.busy and s.canUndo() };
    if (std.mem.eql(u8, name, "redo")) return .{ .enabled = !d.busy and s.canRedo() };
    if (d.busy or d.tab_order) return .{ .enabled = kind == .new_form };
    const selected = s.selection.count() != 0;
    if (editing) |e| return .{ .enabled = switch (e) {
        .cut, .copy, .delete_single => selected,
        .paste => frame.clipboard_has_text,
        .select_all => s.controls.items.len != 0,
    } };
    return .{ .enabled = switch (kind orelse return .{}) {
        .duplicate, .bring_to_front, .send_to_back, .bring_forward, .send_backward => selected,
        .align_lefts, .align_centers, .align_rights, .align_tops, .align_middles, .align_bottoms => s.canAlign(),
        .space_across, .space_down => s.canSpace(),
        .view_code, .new_form, .save_as, .preview => true,
        .view_designer, .tab_order => false,
    } };
}

/// The Build menu's: Stop Build while a build or run goes on, Next and
/// Previous Problem while there is an error or a warning, and Clear Output
/// while there is output; Run Selected Test while a row of the Tests view
/// is selected, Run Failed Tests while a test failed; Build and Run
/// Program always, starting again what runs.
fn buildStatus(frame: *const Frame, kind: build_commands.Kind) Status {
    return .{ .enabled = switch (kind) {
        .build, .run_program, .run_tests, .list_tests, .select_configuration, .show_compile_command, .find_code_location => true,
        .stop_build => if (frame.projects.current) |*p| p.build.running() else false,
        .run_selected_test => tests_view.selectedPick(frame) != null,
        .run_failed_tests => if (frame.projects.current) |*p| tests_view.anyFailed(p.build.tests) else false,
        .next_problem, .prev_problem => for (frame.problem_list.items) |p| {
            if (p.severity != .note) break true;
        } else false,
        .clear_output => frame.output.buf.len() != 0,
    } };
}

/// The toggles of Find in Files are checked by their option; replacing needs
/// a replacement and a match.
fn findStatus(frame: *Frame, kind: find_in_files.Kind) Status {
    const f = &frame.find;
    return switch (kind) {
        .toggle_find_match_case => .{ .checked = f.options.match_case },
        .toggle_find_whole_word => .{ .checked = f.options.whole_word },
        .toggle_find_pattern => .{ .checked = f.options.pattern },
        .replace_match, .replace_all_in_files => .{ .enabled = f.replacement != null and f.count != 0 },
        .find_in_files, .replace_in_files, .find_include, .find_exclude => .{},
    };
}
