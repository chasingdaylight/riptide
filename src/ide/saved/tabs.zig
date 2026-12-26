//! What each tab's view keeps from frame to frame (`panels.View.States`)
//! as plain data, for the interface's next code to make it from again
//! (#787): where it is scrolled to, its cursor, what was typed into its
//! fields. A tab is named by its ID, which `ui/panels/Saved.zig` keeps.

const std = @import("std");
const text = @import("rstd").text;
const ui = @import("../../ui/__root__.zig");
const agent_view = @import("../agents/acp/view.zig");
const changes_view = @import("../agents/changes_view.zig");
const debugger_tabs = @import("debugger_tabs.zig");
const designer_view = @import("../designer_view.zig");
const disasm_view = @import("../debugger/disasm/view.zig");
const fields = @import("fields.zig");
const files_view = @import("../files_view.zig");
const find_view = @import("../find_view.zig");
const git_commands = @import("../git_commands.zig");
const git_diff_view = @import("../git_diff_view.zig");
const git_view = @import("../git_view.zig");
const memory_view = @import("../debugger/memory/view.zig");
const output_view = @import("../output_view.zig");
const packages_view = @import("../packages_view.zig");
const problems_view = @import("../problems_view.zig");
const properties_view = @import("../properties_view.zig");
const proposal_view = @import("../agents/proposal_view.zig");
const server_log = @import("../server_log.zig");
const sessions_view = @import("../sessions_view.zig");
const symbols_view = @import("../symbols_view.zig");
const tests_view = @import("../tests_view.zig");
const text_view = @import("../text_view.zig");
const toolbox_view = @import("../toolbox_view.zig");
const undo_tree_view = @import("../undo_tree_view.zig");
const user_settings_view = @import("../user_settings_view.zig");
const watch_table = @import("../debugger/watch/table.zig");
const watch_views = @import("../debugger/watch/views.zig");

const Allocator = std.mem.Allocator;
const Field = fields.Field;
const Query = fields.Query;
const States = ui.panels.View.States;
const Tree = ui.panels.Tree;

/// A view of rows.
pub const Rows = struct {
    scroll: ui.core.ScrollPt = .{},
    cursor: ui.widgets.ScrollListPoint = .{ 0, 0 },
};

pub const Text = struct { column: ?text.cursors.ColumnMode = null };
/// The version of the text and the build's run that a log last showed.
pub const Log = struct { version: u64 = 0, runs: u64 = 0 };
pub const Files = struct { filter: []const u8 = "", show_ignored: bool = true };
pub const Git = struct {
    selected: ?usize = null,
    /// The command of the field last pressed.
    field: []const u8 = "",
    editing: bool = false,
    message: []const u8 = "",
    branch: []const u8 = "",
    messages_done: u64 = 0,
    branches_made: u64 = 0,
};
pub const Tests = struct { key: ?u64 = null, results_at: [2]u64 = .{ 0, 0 } };
pub const Packages = struct { query: []const u8 = "", seeded: bool = false };
pub const Properties = struct { menu_at: ?usize = null };
pub const Settings = struct { save_as: []const u8 = "" };
pub const Problems = struct { shown: ?usize = null };
pub const Agent = struct {
    prompt: []const u8 = "",
    seen_rows: i64 = 0,
    at_end: bool = true,
    show_log: bool = false,
    unfolded: []const usize = &.{},
};

/// A tab's state; what its view does not have is null.
pub const Tab = struct {
    id: ui.panels.Panel.Id = 0,
    rows: ?Rows = null,
    editor: ?ui.editor.Saved = null,
    query: ?Query = null,
    /// The field being edited, or last edited.
    edit: ?Field = null,
    text: ?Text = null,
    log: ?Log = null,
    files: ?Files = null,
    git: ?Git = null,
    tests: ?Tests = null,
    packages: ?Packages = null,
    properties: ?Properties = null,
    settings: ?Settings = null,
    problems: ?Problems = null,
    agent: ?Agent = null,
    table: ?debugger_tabs.Table = null,
    memory: ?debugger_tabs.Memory = null,
    disasm: ?debugger_tabs.Disasm = null,
};

pub const Tabs = struct { list: []const Tab = &.{} };

/// The states in `states` of the tabs of `tree`, in `arena`; the strings
/// are the states' own.
pub fn take(arena: Allocator, tree: *const Tree, states: *const States) Allocator.Error!Tabs {
    var list: std.ArrayList(Tab) = .empty;
    var it: ?*ui.panels.Panel = tree.root;
    while (it) |p| : (it = p.nextPre(tree.root)) {
        for (p.tabs.items) |t| if (try takeTab(arena, states, t)) |s| try list.append(arena, s);
    }
    return .{ .list = list.items };
}

/// Gives the tabs of `tree` their states from `saved`; one of a tab that
/// is not there, or shows another view, is passed over.
pub fn make(saved: *const Tabs, tree: *const Tree, states: *States) Allocator.Error!void {
    for (saved.list) |*s| try makeTab(s, states, tree.tabFromId(s.id) orelse continue);
}

/// What the states of the views are kept as: one of these for each kind.
const Kind = enum { text, designer, files, output, log, find, tests, git, packages, properties, settings, problems, agent, list, table, memory, disasm };

fn kindOf(view: []const u8) ?Kind {
    const named = [_]struct { []const u8, Kind }{
        .{ text_view.name, .text },
        .{ designer_view.name, .designer },
        .{ files_view.name, .files },
        .{ output_view.name, .output },
        .{ server_log.zig_name, .log },
        .{ server_log.c_name, .log },
        .{ find_view.name, .find },
        .{ tests_view.name, .tests },
        .{ git_view.name, .git },
        .{ packages_view.name, .packages },
        .{ properties_view.name, .properties },
        .{ user_settings_view.name, .settings },
        .{ user_settings_view.project_name, .settings },
        .{ problems_view.name, .problems },
        .{ agent_view.name, .agent },
        .{ toolbox_view.name, .list },
        .{ symbols_view.name, .list },
        .{ undo_tree_view.name, .list },
        .{ git_diff_view.name, .list },
        .{ changes_view.name, .list },
        .{ proposal_view.name, .list },
        .{ sessions_view.name, .list },
        .{ memory_view.name, .memory },
        .{ disasm_view.name, .disasm },
    };
    for (named) |n| if (std.mem.eql(u8, view, n[0])) return n[1];
    return if (watch_views.isTable(view)) .table else null;
}

/// The states of rows alone, which differ by name only.
const List = toolbox_view.TabState;
comptime {
    for ([_]type{ symbols_view.TabState, undo_tree_view.TabState, git_diff_view.TabState, changes_view.TabState, proposal_view.TabState, sessions_view.TabState }) |T| {
        std.debug.assert(@typeInfo(T).@"struct".field_names.len == 2 and @sizeOf(T) == @sizeOf(List));
    }
}

fn rowsOf(st: anytype) Rows {
    return .{ .scroll = st.scroll_pt, .cursor = st.cursor };
}

fn putRows(st: anytype, saved: ?Rows) void {
    const r = saved orelse return;
    st.scroll_pt = r.scroll;
    st.cursor = r.cursor;
}

fn takeTab(arena: Allocator, states: *const States, t: *const ui.panels.Tab) Allocator.Error!?Tab {
    const id = t.id;
    switch (kindOf(t.view) orelse return null) {
        .text => {
            const st = states.find(text_view.TabState, id) orelse return null;
            return .{ .id = id, .editor = try .take(arena, &st.ed), .query = .take(&st.query), .text = .{ .column = st.column } };
        },
        .designer => {
            const st = states.find(designer_view.TabState, id) orelse return null;
            return .{ .id = id, .query = .take(&st.query) };
        },
        .files => {
            const st = states.find(files_view.TabState, id) orelse return null;
            return .{ .id = id, .rows = rowsOf(st), .query = .take(&st.query), .files = .{ .filter = st.filter(), .show_ignored = st.show_ignored } };
        },
        .output => {
            const st = states.find(output_view.TabState, id) orelse return null;
            return .{ .id = id, .editor = try .take(arena, &st.ed), .log = .{ .version = st.version, .runs = st.runs } };
        },
        .log => {
            const st = states.find(server_log.TabState, id) orelse return null;
            return .{ .id = id, .editor = try .take(arena, &st.ed), .log = .{ .version = st.version } };
        },
        .find => {
            const st = states.find(find_view.TabState, id) orelse return null;
            return .{ .id = id, .rows = rowsOf(st), .query = .take(&st.query) };
        },
        .tests => {
            const st = states.find(tests_view.TabState, id) orelse return null;
            return .{ .id = id, .rows = rowsOf(st), .tests = .{ .key = st.key, .results_at = st.results_at } };
        },
        .git => {
            const st = states.find(git_view.TabState, id) orelse return null;
            return .{ .id = id, .rows = rowsOf(st), .edit = .take(&st.edit, &st.edit_buf), .git = .{
                .selected = st.selected,
                .field = st.field,
                .editing = st.editing,
                .message = st.message_buf[0..st.message_len],
                .branch = st.branch_buf[0..st.branch_len],
                .messages_done = st.messages_done,
                .branches_made = st.branches_made,
            } };
        },
        .packages => {
            const st = states.find(packages_view.TabState, id) orelse return null;
            return .{ .id = id, .rows = rowsOf(st), .edit = .take(&st.edit, &st.buf), .packages = .{ .query = st.query_buf[0..st.query_len], .seeded = st.seeded } };
        },
        .properties => {
            const st = states.find(properties_view.TabState, id) orelse return null;
            return .{ .id = id, .rows = rowsOf(st), .edit = .take(&st.edit, &st.buf), .properties = .{ .menu_at = st.menu_at } };
        },
        .settings => {
            const st = states.find(user_settings_view.TabState, id) orelse return null;
            return .{ .id = id, .rows = rowsOf(st), .edit = .take(&st.edit, &st.buf), .settings = .{ .save_as = st.save_buf[0..st.save_len] } };
        },
        .problems => {
            const st = states.find(problems_view.TabState, id) orelse return null;
            return .{ .id = id, .rows = rowsOf(st), .problems = .{ .shown = st.shown } };
        },
        .agent => {
            const st = states.find(agent_view.TabState, id) orelse return null;
            return .{ .id = id, .rows = rowsOf(st), .edit = .take(&st.edit, &st.edit_buf), .agent = .{
                .prompt = st.prompt_buf[0..st.prompt_len],
                .seen_rows = st.seen_rows,
                .at_end = st.at_end,
                .show_log = st.show_log,
                .unfolded = st.unfolded[0..st.unfolded_len],
            } };
        },
        .list => {
            const st = states.find(List, id) orelse return null;
            return .{ .id = id, .rows = rowsOf(st) };
        },
        .table => {
            const st = states.find(watch_table.TabState, id) orelse return null;
            return .{ .id = id, .edit = .take(&st.edit, &st.buf), .query = .take(&st.filter.query), .table = try .take(arena, st) };
        },
        .memory => {
            const st = states.find(memory_view.TabState, id) orelse return null;
            return .{ .id = id, .edit = .take(&st.edit, &st.buf), .query = .take(&st.find.query), .memory = .take(st) };
        },
        .disasm => {
            const st = states.find(disasm_view.TabState, id) orelse return null;
            return .{ .id = id, .editor = try .take(arena, &st.ed), .query = .take(&st.query), .disasm = .take(st) };
        },
    }
}

fn makeTab(s: *const Tab, states: *States, t: *const ui.panels.Tab) Allocator.Error!void {
    const id = t.id;
    const none: Field = .{};
    const edit = if (s.edit) |*e| e else &none;
    switch (kindOf(t.view) orelse return) {
        .text => {
            const st = try states.get(text_view.TabState, id);
            if (s.editor) |*e| st.ed = e.make();
            if (s.query) |*q| q.put(&st.query);
            if (s.text) |x| st.column = x.column;
        },
        .designer => if (s.query) |*q| q.put(&(try states.get(designer_view.TabState, id)).query),
        .files => {
            const st = try states.get(files_view.TabState, id);
            putRows(st, s.rows);
            if (s.query) |*q| q.put(&st.query);
            const x = s.files orelse return;
            st.filter_len = fields.copy(&st.filter_buf, x.filter);
            st.show_ignored = x.show_ignored;
        },
        .output => {
            const st = try states.get(output_view.TabState, id);
            if (s.editor) |*e| st.ed = e.make();
            const x = s.log orelse return;
            st.version = x.version;
            st.runs = x.runs;
        },
        .log => {
            const st = try states.get(server_log.TabState, id);
            if (s.editor) |*e| st.ed = e.make();
            if (s.log) |x| st.version = x.version;
        },
        .find => {
            const st = try states.get(find_view.TabState, id);
            putRows(st, s.rows);
            if (s.query) |*q| q.put(&st.query);
        },
        .tests => {
            const st = try states.get(tests_view.TabState, id);
            putRows(st, s.rows);
            const x = s.tests orelse return;
            st.key = x.key;
            st.results_at = x.results_at;
        },
        .git => {
            const st = try states.get(git_view.TabState, id);
            putRows(st, s.rows);
            st.edit = edit.make(&st.edit_buf);
            const x = s.git orelse return;
            st.selected = x.selected;
            st.field = for (git_commands.specs) |spec| {
                if (std.mem.eql(u8, spec.name, x.field)) break spec.name;
            } else "";
            st.editing = x.editing;
            st.message_len = fields.copy(&st.message_buf, x.message);
            st.branch_len = fields.copy(&st.branch_buf, x.branch);
            st.messages_done = x.messages_done;
            st.branches_made = x.branches_made;
        },
        .packages => {
            const st = try states.get(packages_view.TabState, id);
            putRows(st, s.rows);
            st.edit = edit.make(&st.buf);
            const x = s.packages orelse return;
            st.query_len = fields.copy(&st.query_buf, x.query);
            st.seeded = x.seeded;
        },
        .properties => {
            const st = try states.get(properties_view.TabState, id);
            putRows(st, s.rows);
            st.edit = edit.make(&st.buf);
            if (s.properties) |x| st.menu_at = x.menu_at;
        },
        .settings => {
            const st = try states.get(user_settings_view.TabState, id);
            putRows(st, s.rows);
            st.edit = edit.make(&st.buf);
            if (s.settings) |x| st.save_len = fields.copy(&st.save_buf, x.save_as);
        },
        .problems => {
            const st = try states.get(problems_view.TabState, id);
            putRows(st, s.rows);
            if (s.problems) |x| st.shown = x.shown;
        },
        .agent => {
            const st = try states.get(agent_view.TabState, id);
            putRows(st, s.rows);
            st.edit = edit.make(&st.edit_buf);
            const x = s.agent orelse return;
            st.prompt_len = fields.copy(&st.prompt_buf, x.prompt);
            st.seen_rows = x.seen_rows;
            st.at_end = x.at_end;
            st.show_log = x.show_log;
            st.unfolded_len = @min(x.unfolded.len, st.unfolded.len);
            @memcpy(st.unfolded[0..st.unfolded_len], x.unfolded[0..st.unfolded_len]);
        },
        .list => putRows(try states.get(List, id), s.rows),
        .table => {
            const st = try states.get(watch_table.TabState, id);
            st.edit = edit.make(&st.buf);
            if (s.query) |*q| q.put(&st.filter.query);
            if (s.table) |*x| x.put(st);
        },
        .memory => {
            const st = try states.get(memory_view.TabState, id);
            st.edit = edit.make(&st.buf);
            if (s.query) |*q| q.put(&st.find.query);
            if (s.memory) |x| x.put(st);
        },
        .disasm => {
            const st = try states.get(disasm_view.TabState, id);
            if (s.editor) |*e| st.ed = e.make();
            if (s.query) |*q| q.put(&st.query);
            if (s.disasm) |x| x.put(st);
        },
    }
}
