//! Tests: what the frame keeps that is only data, written as text and put
//! in a new frame, with nothing left of the old one; and that no field of
//! the frame or of what it keeps is forgotten.

const std = @import("std");
const documents = @import("../../documents.zig");
const expectFields = @import("fields.zig").expect;
const frame_test = @import("../../_test/frame.zig");
const project_mod = @import("../../../project/__root__.zig");
const Frame = @import("../../Frame.zig");
const Saved = @import("../frame.zig");
const ui = @import("../../../ui/__root__.zig");
const written = @import("../written.zig");

const testing = std.testing;
const gpa = testing.allocator;
const io = testing.io;

/// All but the project, whose folder is made for the test.
const full: Saved = .{
    .font_size = 13,
    .last_dpi = 144,
    .frames_alive = 77,
    .focus = .{ .text_panel = 1, .text_tab = 2, .design_tab = 3, .agent_tab = 4, .undo_tree_design = true, .attention = 5 },
    .output = .{ .text = .{ .original = "zig build\nmain.zig:3:1: error: no\n", .pieces = &.{.{ .len = 34 }}, .selections = &.{.{}}, .version = 9 }, .runs = 2, .shown = 24, .ended = false },
    .problem = 1,
    .places = .{ .list = &.{ .{ .path = "a.zig", .line = 3, .column = 2 }, .{ .path = "b.zig", .line = 9, .column = 1 } }, .index = 1 },
    .find = .{
        .needle = "one",
        .replacement = "two",
        .include = "src/",
        .exclude = "gen/",
        .options = .{ .match_case = true, .whole_word = true, .pattern = true },
        .files = &.{.{ .path = "a.zig", .hits = &.{.{ .line = 3, .column = 2, .min = 40, .max = 43, .text = "a one\xff", .start = 2, .end = 5 }} }},
        .count = 1,
        .searched = true,
    },
    .tests = .{ .times = &.{ .{ .key = "test\x00root.adds", .ns = 5 }, .{ .key = "test\x00root.takes", .ns = 1 << 40 } }, .seen = 3, .selected = .{ .test_ = 1 }, .selected_run = 4 },
    .git_writes = .{ .messages_done = 1, .branches_made = 2, .done = 3 },
    .changes = .{ .root = "here", .started = true, .bases = &.{.{ .path = "a.zig", .text = "const a = 1;\n", .stamp = null }} },
    .maps_listed = 2,
    .user_unsaved = true,
    .packages = .{ .fetched = true, .offered = &.{.c}, .suggested = .c },
    .disk_checked = 6,
    .terminal_watch = .{ .pending = true, .agent = true, .wrote_us = 7, .looked_us = 8 },
    .status = "Saved a.zig",
};

test "ide saved frame: what is only data" {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "src/ui");
    try tmp.dir.createDirPath(io, "docs");
    try tmp.dir.writeFile(io, .{ .sub_path = "src/ui/a.zig", .data = "" });
    // as the settings write themselves, one of them not at its default
    var settings: project_mod.Settings = try .read(gpa, "run_step: \"go\"\n");
    defer settings.deinit();
    var want = full;
    want.project = .{
        .root = try arena.print(".zig-cache/tmp/{s}", .{tmp.sub_path}),
        .named = true,
        .settings = try settings.write(arena),
        .folders = &.{ .{ .name = "gone", .open = true }, .{ .name = "inside", .depth = 1 }, .{ .name = "src", .open = true }, .{ .name = "ui", .depth = 1, .open = true } },
        .steps = .{ .listed = &.{.{ .name = "install", .description = "Copies", .default = true }} },
        .listing_output = "half a li",
        .stales = 8,
        .commands_read_at = 7,
        .build = .{
            .kind = .@"test",
            .argv = &.{ "zig", "build", "test" },
            .output = "main.zig:3:1: error: no\n",
            .parsed = 24,
            .end = .{ .failed = "FileNotFound" },
            .root = "here",
            .found = &.{ .{ .path = "main.zig", .line = 3, .severity = .@"error", .message = "no" }, .{ .path = "main.zig", .line = 5, .column = 4, .end_column = 6, .severity = .note, .message = "here", .source = "zig" } },
            .runs = 2,
            .tests = .{ .binaries = &.{.{ .name = "test", .state = .ran, .path = "test.exe" }}, .tests = &.{.{ .binary = 0, .name = "root.adds", .status = .fail, .leaks = 1, .ns = 5, .output = "no" }} },
            .tests_seen = 4,
            .tests_ended = 1,
        },
    };

    var old: frame_test.Fixture = undefined;
    try old.init();
    try want.put(&old.frame, io);
    try want.putProblem(&old.frame);
    const first = try written.write(arena, try Saved.take(arena, &old.frame));
    old.deinit();
    try testing.expectEqualDeep(want, try written.read(Saved, arena, first));

    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    const read = try written.read(Saved, arena, first);
    try read.put(&f.frame, io);
    try read.putProblem(&f.frame);
    try testing.expectEqualStrings(first, try written.write(arena, try Saved.take(arena, &f.frame)));

    // the folders are open once they are read, and one that is gone is not there
    const p = if (f.frame.projects.current) |*x| x else return error.TestUnexpectedResult;
    const rows = try p.tree.rows(arena, io, .{});
    try testing.expectEqual(@as(usize, 4), rows.len);
    for (rows, [_][]const u8{ "docs", "src", "ui", "a.zig" }) |r, name| try testing.expectEqualStrings(name, r.node.name);
}

test "ide saved frame: an output that cannot be made is an error, and the frame ends well" {
    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    var bad = full;
    bad.output.text.pieces = &.{.{ .len = 1000 }};
    try testing.expectError(error.BadSaved, bad.put(&f.frame, io));
}

test "ide saved frame: every field of what the frame keeps is written or begun again" {
    try expectFields(Frame, &.{
        // here
        "font_size",               "last_dpi",       "output",         "problem_cursor",  "history",       "find",            "tests",
        "git_writes",              "agent_changes",  "user_unsaved",   "last_text_panel", "last_text_tab", "last_design_tab", "last_agent_tab",
        "undo_tree_design",        "disk_checked",   "projects",       "terminal_watch",  "status",        "status_buf",      "packages",
        // the user's file's text (`Frame.userText`), and the parts named
        "key_map",                 "theme_settings", "font_settings",  "symbols",         "renderer",      "unusual_marking", "infer_parameters",
        "full_memory_crash_dumps", "trust",          "user_path_maps", "user_debugging",  "session",       "window_place",
        // forms of their own: `ui/panels/Saved.zig`, `tabs.zig`, `texts.zig`
           "tree",
        "panel_frame",             "documents",      "designs",
    }, &.{
        // given again by the window
        "fonts",            "io",                  "user_path", "shell",          "clipboard_has_text", "clipboard_has_image", "clipboard_image",
        // made again from the others
        "problem_list",     "placements",          "theme",     "theme_arenas",   "theme_arena",        "fonts_changed",       "git",
        "git_diffs",        "git_blames",          "analysis",  "sessions",
        // of one frame, of a menu or of a question that is answered first
              "queue",              "lister",              "rebind",
        "text_edit_mode",   "text_edit_multiline", "assist",    "link_asked",     "disk_asked",         "popup_keys",          "copy_text",
        "redraw_in_us",     "window_focused",      "menu_open", "exit_requested", "exit_question",      "close_asked",         "close_answer",
        "status_of_window",
        // what runs (#787, the parts that follow)
        "debugger",            "servers",   "new_project",    "terminals",          "mcp",                 "claude_ide",
        "acp",
    });
    try expectFields(ui.panels.Frame, &.{ "states", "frames_alive", "attention" }, &.{ "gpa", "tree", "rules", "user", "queue", "specs", "bindings", "availability", "layout_reset", "last_content", "drag", "query_open", "tab_settings", "menu_bar", "split_new", "hoist" });
    try expectFields(@FieldType(Frame, "projects"), &.{ "current", "named", "recent" }, &.{ "gpa", "process_options", "cwd", "saver" });
    try expectFields(project_mod.Project, &.{ "root", "settings", "tree", "steps", "listing_output", "build", "stales", "commands_read_at" }, &.{ "gpa", "name", "compile_commands", "steps_arena", "listing", "files_arena", "all_files", "saver" });
    try expectFields(project_mod.Tree, &.{ "root_path", "root" }, &.{ "arena", "stale" });
    try expectFields(project_mod.Build, &.{ "kind", "argv", "output", "parsed", "end", "root", "found", "runs", "tests", "tests_seen", "tests_ended" }, &.{ "gpa", "process", "run_arena", "arena", "test_run", "tests_running", "tests_arena", "fallback" });
    try expectFields(@FieldType(Frame, "output"), &.{ "buf", "runs", "shown", "ended" }, &.{});
    try expectFields(@FieldType(Frame, "history"), &.{ "places", "index" }, &.{"gpa"});
    try expectFields(@FieldType(Frame, "find"), &.{ "needle", "replacement", "include", "exclude", "options", "files", "count", "searched" }, &.{ "gpa", "arena" });
    try expectFields(@FieldType(Frame, "tests"), &.{ "times", "seen", "selected", "selected_run" }, &.{"gpa"});
    // an action that runs ends before a reload, and a question is answered
    try expectFields(@FieldType(Frame, "git_writes"), &.{ "messages_done", "branches_made", "done" }, &.{ "gpa", "query", "doing", "asking", "question", "detail", "asked_input", "asked_arena", "running", "command", "deleting", "branches", "branch_query", "branch_arena" });
    try expectFields(@FieldType(Frame, "agent_changes"), &.{ "root", "started", "bases" }, &.{ "gpa", "arena", "index", "scan_arena", "files", "scanned_us", "asking" });
    try expectFields(@FieldType(Frame, "user_path_maps"), &.{ "list", "listed" }, &.{"arena"});
    try expectFields(@FieldType(Frame, "user_debugging"), &.{ "type_views", "steps_past" }, &.{"arena"});
    try expectFields(@FieldType(Frame, "packages"), &.{ "address", "fetched", "offered", "suggested" }, &.{ "gpa", "local", "carried", "fetcher", "wake", "job", "doing", "arena", "index", "installed", "carried_installed", "stale", "wanted" });
    try expectFields(documents.Documents, &.{ "list", "made", "places" }, &.{ "gpa", "queries", "loads", "failed", "async_min_bytes", "stale", "saver", "look_beside" });
}
