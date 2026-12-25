//! The problems the project's build reported, the diagnostics of its
//! language servers and what its analysis found, as the IDE shows them:
//! notes on the lines of the text tabs that show their files, the Problems
//! view's list, and going to one, or to the next or the one before among
//! the errors and warnings, which opens its file at its line and column.
//! They stay on their text as it is edited (`problem_texts.zig`).

const std = @import("std");
const file_tabs = @import("file_tabs.zig");
const history = @import("history.zig");
const problem_texts = @import("problem_texts.zig");
const project_mod = @import("../project/__root__.zig");
const text_view = @import("text_view.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
pub const Severity = project_mod.problems.Severity;
const samePath = project_mod.CompileCommands.samePath;

pub const Problem = project_mod.problems.Problem;

/// The problem gone to last, in the list it belongs to.
pub const Cursor = struct {
    generation: u64 = 0,
    index: ?usize = null,
};

/// The problems of the build and of the language servers, as one list,
/// made again when either changes.
pub const List = struct {
    arena: std.heap.ArenaAllocator,
    items: []const Problem = &.{},
    key: Key = .{},
    /// The texts the last build read.
    build_texts: problem_texts.Texts = .{},
    /// The texts open as `poll` saw them (`Documents.textsKey`).
    texts: u64 = 0,
    /// Counts the times the list changed other than by a build's new
    /// problems, for the cursor.
    generation: u64 = 0,

    const Key = struct {
        runs: u64 = 0,
        found: usize = 0,
        servers: u64 = 0,
        analysis: u64 = 0,
        /// Where the texts edited moved them.
        texts: u64 = 0,
        moves: u64 = 0,
    };

    pub fn init(gpa: Allocator) List {
        return .{ .arena = .init(gpa) };
    }

    pub fn deinit(self: *List) void {
        self.build_texts.deinit(self.arena.child_allocator);
        self.arena.deinit();
    }
};

/// Makes the list again where the texts were edited; before a frame is
/// built, as its views keep the list's strings.
pub fn poll(fr: *Frame) Allocator.Error!void {
    fr.problem_list.texts = fr.documents.textsKey();
    _ = try list(fr);
}

/// The problems of the project's last build, or of the one going on, then
/// those of its language servers, then those of the analysis.
pub fn list(fr: *Frame) Allocator.Error![]const Problem {
    const l = &fr.problem_list;
    const build: []const Problem = if (fr.projects.current) |*p| p.build.problemsFound() else &.{};
    const runs = if (fr.projects.current) |*p| p.build.runs else 0;
    const key: List.Key = .{ .runs = runs, .found = build.len, .servers = fr.servers.version, .analysis = fr.analysis.version, .texts = l.texts, .moves = fr.servers.moves() };
    if (std.meta.eql(key, l.key)) return l.items;
    // a build has just saved what it reads
    const gpa = l.arena.child_allocator;
    if (key.runs != l.key.runs) l.build_texts.clear(gpa);
    try l.build_texts.addOpen(gpa, fr);
    if (key.runs != l.key.runs or key.servers != l.key.servers or key.analysis != l.key.analysis or key.found < l.key.found) l.generation += 1;
    const texts_were = l.key.texts;
    l.key = key;
    _ = l.arena.reset(.retain_capacity);
    const a = l.arena.allocator();
    var follower: problem_texts.Follower = .init(fr, a);
    var out: std.ArrayList(Problem) = .empty;
    for (build) |p| {
        var copy = try follower.follow(&l.build_texts, p);
        copy.path = try a.dupe(u8, p.path);
        copy.message = try a.dupe(u8, p.message);
        try out.append(a, copy);
    }
    try fr.servers.appendProblems(a, &out);
    try fr.analysis.appendProblems(a, &out, &follower);
    // an edit may bring together two that are the same
    if (out.items.len != l.items.len and key.texts != texts_were) l.generation += 1;
    l.items = out.items;
    return l.items;
}

/// The problem gone to last, if it is of the list shown.
pub fn current(fr: *Frame) ?usize {
    const g = fr.problem_list.generation;
    if (fr.problem_cursor.generation != g) fr.problem_cursor = .{ .generation = g };
    return fr.problem_cursor.index;
}

fn severityOf(s: Severity) ui.editor.Severity {
    return switch (s) {
        .@"error" => .@"error",
        .warning => .warning,
        .note => .note,
    };
}

/// The notes of the problems in the file `path`, in `arena`.
pub fn notesOf(fr: *Frame, arena: Allocator, path: []const u8) Allocator.Error![]const ui.editor.Note {
    const all = try list(fr);
    if (all.len == 0) return &.{};
    const io = fr.io orelse return &.{};
    const here = try fr.projects.absolute(arena, io, path);
    var out: std.ArrayList(ui.editor.Note) = .empty;
    for (all) |p| {
        if (!samePath(try fr.projects.absolute(arena, io, p.path), here)) continue;
        try out.append(arena, .{
            .line = p.line -| 1,
            .severity = severityOf(p.severity),
            .message = p.message,
            .start = p.column -| 1,
            .end = if (p.end_column != 0) p.end_column - 1 else null,
        });
    }
    return out.items;
}

/// Chooses problem `index`, for the next and the one before to go on
/// from, and says what it is in the status bar.
pub fn choose(fr: *Frame, index: usize) void {
    const all = fr.problem_list.items;
    if (index >= all.len) return;
    _ = current(fr);
    fr.problem_cursor.index = index;
    var buf: [512]u8 = undefined;
    const p = all[index];
    fr.setStatus(std.fmt.bufPrint(&buf, "{t}: {s}", .{ p.severity, p.message }) catch p.message);
}

/// Opens the file of problem `index` at its line and column, and chooses it.
pub fn goTo(fr: *Frame, index: usize, arena: Allocator) Allocator.Error!void {
    const all = try list(fr);
    if (index >= all.len) return;
    const p = all[index];
    try openAt(fr, p.path, p.line, p.column, arena);
    choose(fr, index);
}

/// The text `find_code_location` takes for problem `p`: `PATH:LINE:COL`,
/// as the reference's, in `arena`.
pub fn location(arena: Allocator, p: Problem) Allocator.Error![]const u8 {
    return arena.print("{s}:{d}:{d}", .{ p.path, p.line, p.column });
}

/// Opens the place `PATH:LINE:COL`, `PATH:LINE` or `PATH` (`find_code_location`).
pub fn findCodeLocation(fr: *Frame, text: []const u8, arena: Allocator) Allocator.Error!void {
    var path = text;
    var line: u32 = 1;
    var column: u32 = 1;
    if (trailingNumber(path)) |a| {
        path = a.rest;
        line = a.n;
        if (trailingNumber(path)) |b| {
            path = b.rest;
            column = line;
            line = b.n;
        }
    }
    if (path.len == 0) return;
    try openAt(fr, path, line, column, arena);
}

/// `:N` at the end of `s`: N and what is before it.
fn trailingNumber(s: []const u8) ?struct { n: u32, rest: []const u8 } {
    const colon = std.mem.findScalarLast(u8, s, ':') orelse return null;
    const n = std.fmt.parseInt(u32, s[colon + 1 ..], 10) catch return null;
    return .{ .n = n, .rest = s[0..colon] };
}

/// Opens `path` at 1-based `line` and `column`, as `show`, recording the
/// place gone from and the one gone to in the history.
fn openAt(fr: *Frame, path: []const u8, line: u32, column: u32, arena: Allocator) Allocator.Error!void {
    const from: ?history.Place = if (history.here(fr)) |p| .{ .path = try arena.dupe(u8, p.path), .line = p.line, .column = p.column } else null;
    const to = try openPath(fr, arena, path);
    try show(fr, to, line, column, arena);
    try fr.history.record(from, .{ .path = to, .line = line, .column = column });
}

/// Opens `path` at 1-based `line` and `column` in a text tab; a form's
/// file shown in the designer is switched to its text.
pub fn show(fr: *Frame, path: []const u8, line: u32, column: u32, arena: Allocator) Allocator.Error!void {
    try file_tabs.openFile(fr, try openPath(fr, arena, path));
    var tab = fr.tree.focused.selected_tab orelse return;
    if (!std.mem.eql(u8, tab.view, text_view.name)) {
        try file_tabs.switchView(fr, tab.id, .code);
        tab = fr.textTab(tab.id) orelse return;
    }
    const st = try fr.panel_frame.states.get(text_view.TabState, tab.id);
    st.ed.goto_line = @max(line, 1);
    st.ed.goto_column = column -| 1;
}

/// The path to open `path` by: that of the document or the form's file
/// that is the same file, if one is open, so that its tab is the one shown.
pub fn openPath(fr: *Frame, arena: Allocator, path: []const u8) Allocator.Error![]const u8 {
    const io = fr.io orelse return path;
    const want = try fr.projects.absolute(arena, io, path);
    for (fr.documents.list.items) |d| {
        if (samePath(try fr.projects.absolute(arena, io, d.path), want)) return d.path;
    }
    for (fr.designs.list.items) |e| {
        const where = (e.design() orelse continue).where orelse continue;
        for (where.paths) |p| if (p.len != 0 and samePath(try fr.projects.absolute(arena, io, p), want)) return try arena.dupe(u8, p);
    }
    return path;
}

/// Goes to the next error or warning after the one gone to last, or the
/// one before it, going round the ends; the status bar says when there is
/// none.
pub fn step(fr: *Frame, forward: bool, arena: Allocator) Allocator.Error!void {
    const all = try list(fr);
    const n = all.len;
    const from = current(fr);
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const at = if (forward)
            (if (from) |f| f + 1 + i else i) % n
        else
            (if (from) |f| f + n - 1 - i else n - 1 - i) % n;
        if (all[at].severity == .note) continue;
        return goTo(fr, at, arena);
    }
    fr.status = "No problems";
}
