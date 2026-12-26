//! Tests: what the tabs' views keep, written as text and made again: the
//! states of every kind of view, each with every field set, and that no
//! field of a view's state is forgotten.

const std = @import("std");
const ui = @import("../../../ui/__root__.zig");
const expectFields = @import("fields.zig").expect;
const fields = @import("../fields.zig");
const query_bar = @import("../../query_bar.zig");
const tabs = @import("../tabs.zig");
const views = @import("../../views.zig");
const written = @import("../written.zig");

const testing = std.testing;
const gpa = testing.allocator;
const panels = ui.panels;

/// Every part of a tab's state, with no field at its default.
const full: tabs.Tab = .{
    .rows = .{ .scroll = .{ .idx = 3, .off = 0.5 }, .cursor = .{ 1, 7 } },
    .editor = .{ .scroll = .{ .y = .{ .idx = 9 } }, .contain_cursor = true, .goto_line = 4, .closed = &.{ 2, 5 }, .version = 6, .lines = 30 },
    .query = .{ .open = true, .kind = .replace, .contents_focused = true, .field = .{ .text = "find me", .cursor = 4, .mark = 1 }, .needle = "needle", .with = "with" },
    .edit = .{ .text = "half typ", .cursor = 8, .mark = 2 },
    .text = .{ .column = .{ .from = .{ .row = 1, .column = 2 }, .to = .{ .row = 3, .column = 4 }, .count = 2 } },
    .log = .{ .version = 11, .runs = 2 },
    .files = .{ .filter = "*.zig", .show_ignored = false },
    .git = .{ .selected = 3, .field = "git_commit", .editing = true, .message = "a message", .branch = "b", .messages_done = 5, .branches_made = 6 },
    .tests = .{ .key = 77, .results_at = .{ 1, 2 } },
    .packages = .{ .query = "zls", .seeded = true },
    .properties = .{ .menu_at = 2 },
    .settings = .{ .save_as = "Mine" },
    .problems = .{ .shown = 4 },
    .agent = .{ .prompt = "do it", .seen_rows = 12, .at_end = false, .show_log = true, .unfolded = &.{ 1, 4 } },
    .table = .{ .scroll = .{ .idx = 2 }, .cursor_key = .{ .parent_hash = 1, .child_id = 2 }, .cursor_cell = 3, .editing = true, .edit_watch = 4, .bitmaps = &.{.{ .key = 5, .last_used = 6, .view = .{ .zoom = 2 } }}, .selected = "p.x" },
    .memory = .{ .scroll = .{ .idx = 8 }, .cursor = 16, .mark = 20, .editing = true, .first_digit = 10, .inited = true, .last_cursor = 1, .last_view = .{ .min = 1, .max = 2 }, .last_columns = 16, .center = false, .contain = true, .addr_editing = true, .go = true, .go_expr = true, .find_kind = .bytes, .find_backward = true, .find_hit = .{ .min = 3, .max = 5 } },
    .disasm = .{ .followed = 1, .accept = true, .look_vaddr = 2, .look_process = .{ .index = 1 }, .look_gen = 3, .goto_vaddr = 4 },
};

test "ide saved tabs: the state of a tab of each view" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tree: panels.Tree = try .init(gpa, .x);
    defer tree.deinit();
    var list: std.ArrayList(tabs.Tab) = .empty;
    for (&views.rules) |*r| {
        const t = try tree.openTab(tree.root, r.name);
        var s = full;
        s.id = t.id;
        try list.append(arena, s);
    }
    var states: panels.View.States = .init(gpa);
    defer states.deinit();
    try tabs.make(&.{ .list = list.items }, &tree, &states);
    const first = try written.write(arena, try tabs.take(arena, &tree, &states));

    var again: panels.View.States = .init(gpa);
    defer again.deinit();
    const read = try written.read(tabs.Tabs, arena, first);
    try tabs.make(&read, &tree, &again);
    try testing.expectEqualStrings(first, try written.write(arena, try tabs.take(arena, &tree, &again)));

    // every view but the terminals, whose sessions are kept by themselves,
    // has a state, and every part of `full` came back from one
    try testing.expectEqual(views.rules.len - 2, read.list.len);
    inline for (@typeInfo(tabs.Tab).@"struct".field_names) |name| {
        if (comptime std.mem.eql(u8, name, "id")) continue;
        const want = @field(full, name) orelse return error.TestUnexpectedResult;
        for (read.list) |*t| {
            if (@field(t, name)) |got| break try testing.expectEqualDeep(want, got);
        } else return error.TestUnexpectedResult;
    }
}

test "ide saved tabs: a tab that is gone, and one that shows another view" {
    var tree: panels.Tree = try .init(gpa, .x);
    defer tree.deinit();
    const t = try tree.openTab(tree.root, "terminal");
    var states: panels.View.States = .init(gpa);
    defer states.deinit();
    var other = full;
    other.id = t.id;
    var gone = full;
    gone.id = 999;
    try tabs.make(&.{ .list = &.{ other, gone } }, &tree, &states);
    try testing.expectEqual(@as(usize, 0), states.map.count());
}

test "ide saved tabs: text longer than its field is cut between characters" {
    var buf: [4]u8 = undefined;
    const e = (fields.Field{ .text = "ab\u{e9}\u{e9}", .cursor = 6, .mark = 9 }).make(&buf);
    try testing.expectEqualStrings("ab\u{e9}", e.text());
    try testing.expectEqual(@as(u64, 4), e.cursor);
    var three: [3]u8 = undefined;
    try testing.expectEqual(@as(usize, 2), fields.copy(&three, "ab\u{e9}"));
}

test "ide saved tabs: every field of a view's state is written or begun again" {
    const rows = [_][]const u8{ "scroll_pt", "cursor" };
    try expectFields(ui.editor.State, &.{ "scroll", "center_cursor", "contain_cursor", "initial_center", "goto_line", "goto_column", "closed" }, &.{ "widest_px", "column_from" });
    try expectFields(@FieldType(ui.editor.State, "closed"), &.{ "rows", "len", "version", "lines" }, &.{});
    try expectFields(query_bar.Query, &.{ "open", "kind", "contents_focused", "input", "edit", "needle_buf", "needle_len", "with_buf", "with_len" }, &.{"edit_rect"});
    try expectFields(ui.widgets.Edit, &.{ "buffer", "len", "cursor", "mark" }, &.{});
    try expectFields(@import("../../text_view.zig").TabState, &.{ "ed", "query", "column" }, &.{});
    try expectFields(@import("../../designer_view.zig").TabState, &.{"query"}, &.{});
    try expectFields(@import("../../files_view.zig").TabState, &(rows ++ .{ "query", "filter_buf", "filter_len", "show_ignored" }), &.{});
    try expectFields(@import("../../output_view.zig").TabState, &.{ "ed", "version", "runs" }, &.{});
    try expectFields(@import("../../server_log.zig").TabState, &.{ "ed", "version" }, &.{});
    try expectFields(@import("../../find_view.zig").TabState, &(rows ++ .{"query"}), &.{});
    try expectFields(@import("../../tests_view.zig").TabState, &(rows ++ .{ "key", "results_at" }), &.{"list_h"});
    try expectFields(@import("../../git_view.zig").TabState, &(rows ++ .{ "selected", "edit_buf", "edit", "field", "editing", "message_buf", "message_len", "branch_buf", "branch_len", "messages_done", "branches_made" }), &.{});
    try expectFields(@import("../../packages_view.zig").TabState, &(rows ++ .{ "buf", "edit", "query_buf", "query_len", "seeded" }), &.{});
    try expectFields(@import("../../properties_view.zig").TabState, &(rows ++ .{ "buf", "edit", "menu_at" }), &.{"editing"});
    try expectFields(@import("../../user_settings_view.zig").TabState, &(rows ++ .{ "buf", "edit", "save_buf", "save_len" }), &.{});
    try expectFields(@import("../../problems_view.zig").TabState, &(rows ++ .{"shown"}), &.{});
    // what is of the keyboard's focus begins again with the boxes
    try expectFields(@import("../../agents/acp/view.zig").TabState, &(rows ++ .{ "edit_buf", "edit", "prompt_buf", "prompt_len", "seen_rows", "at_end", "show_log", "unfolded", "unfolded_len" }), &.{ "was_focused", "last_build", "begin_edit", "editing", "retype" });
    try expectFields(@import("../../toolbox_view.zig").TabState, &rows, &.{});
    try expectFields(@import("../../debugger/watch/table.zig").TabState, &.{ "scroll_pt", "cursor_key", "cursor_cell", "editing", "edit_watch", "buf", "edit", "filter", "views", "selected_buf", "selected_len" }, &.{});
    // the address asked for is asked for again
    try expectFields(@import("../../debugger/memory/view.zig").TabState, &.{ "scroll_pt", "cur", "inited", "last_cursor", "last_view", "last_columns", "center", "contain", "addr_editing", "go", "go_expr", "buf", "edit", "find" }, &.{"asked"});
    try expectFields(@import("../../debugger/memory/find_bar.zig").State, &.{ "query", "kind", "backward", "hit" }, &.{"go"});
    try expectFields(@import("../../debugger/memory/keys.zig").Cursor, &.{ "cursor", "mark", "editing", "first_digit" }, &.{});
    try expectFields(@import("../../debugger/disasm/view.zig").TabState, &.{ "ed", "followed", "query", "accept", "look_vaddr", "look_process", "look_gen", "goto_vaddr" }, &.{});
    try expectFields(panels.Panel, &.{ "id", "parent", "pct_of_parent", "tab_side", "tabs", "selected_tab", "split_axis" }, &.{ "first", "last", "next", "prev", "child_count", "bar_tab", "bar_width", "bar_follow" });
    try expectFields(panels.Tab, &.{ "id", "view", "expr", "settings" }, &.{"panel"});
    try expectFields(panels.Tree, &.{ "root", "focused", "zoom_root", "next_id" }, &.{"gpa"});
}
