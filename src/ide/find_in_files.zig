//! Find in Files (#286): every match of a needle in the project's files,
//! open ones in their text as edited, by file, as rstd's `text.search`
//! finds them (match case, whole words, a pattern), the files picked by
//! include and exclude patterns; and replacing the matches, the selected
//! one or all, once the replacement is shown beside each. The results are
//! the Find Results view's (`find_view.zig`).

const std = @import("std");
const rstd = @import("rstd");
const file_edits = @import("file_edits.zig");
const find_view = @import("find_view.zig");
const output_view = @import("output_view.zig");
const query_bar = @import("query_bar.zig");
const ui = @import("../ui/__root__.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Regs = ui.commands.Regs;
const Spec = ui.commands.Spec;
const Tab = ui.panels.Tab;
const gitignore = rstd.text.gitignore;
const search = rstd.text.search;

pub const Kind = enum { find_in_files, replace_in_files, find_include, find_exclude, toggle_find_match_case, toggle_find_whole_word, toggle_find_pattern, replace_match, replace_all_in_files };

pub const specs = [_]Spec{
    .{ .name = "find_in_files", .display_name = "Find in Files", .description = "Searches the project's files for what is typed, open files in their text as edited.", .search_tags = "search,find,grep,files,project" },
    .{ .name = "replace_in_files", .display_name = "Replace in Files", .description = "Shows each match of Find in Files with what is typed in its place, to replace one or all.", .search_tags = "replace,search,files,project" },
    .{ .name = "find_include", .display_name = "Files to Include", .description = "The files Find in Files searches: patterns as a .gitignore's, between commas; all when empty.", .search_tags = "include,filter,search,files" },
    .{ .name = "find_exclude", .display_name = "Files to Exclude", .description = "The files Find in Files passes over: patterns as a .gitignore's, between commas.", .search_tags = "exclude,filter,search,files" },
    .{ .name = "toggle_find_match_case", .display_name = "Find: Match Case", .description = "Whether Find in Files tells capital letters from small ones.", .search_tags = "case,search,files" },
    .{ .name = "toggle_find_whole_word", .display_name = "Find: Whole Words", .description = "Whether Find in Files finds whole words alone.", .search_tags = "word,search,files" },
    .{ .name = "toggle_find_pattern", .display_name = "Find: Pattern", .description = "Whether Find in Files takes what is typed as a pattern: . any byte, [set], \\d and %d classes, * + ? repeats, ^ and $ a line's ends.", .search_tags = "regex,regular expression,pattern,search,files" },
    .{ .name = "replace_match", .display_name = "Replace Match", .description = "Replaces the match selected in the Find Results view.", .search_tags = "replace,search,files" },
    .{ .name = "replace_all_in_files", .display_name = "Replace All in Files", .description = "Replaces every match in the Find Results view, each file's as one step of its history.", .search_tags = "replace,all,search,files" },
};

comptime {
    for (specs, @typeInfo(Kind).@"enum".field_names) |s, n| std.debug.assert(std.mem.eql(u8, s.name, n));
}

/// At most this many matches are shown.
pub const max_hits = 10_000;
/// Files larger are passed over, as are those with a zero byte early on.
const max_bytes = 4 << 20;

pub const Hit = struct {
    /// 1-based, as compilers count; the column in bytes.
    line: u32,
    column: u32,
    /// The match in the file's text, and its line.
    min: usize,
    max: usize,
    text: []const u8,
    /// The match within `text`.
    start: usize,
    end: usize,
};

pub const File = struct { path: []const u8, hits: []const Hit };

pub const Find = struct {
    gpa: Allocator,
    /// The results, in their own arena.
    arena: std.heap.ArenaAllocator,
    needle: std.ArrayList(u8) = .empty,
    /// Shown in each match's place once Replace in Files is answered.
    replacement: ?std.ArrayList(u8) = null,
    include: std.ArrayList(u8) = .empty,
    exclude: std.ArrayList(u8) = .empty,
    options: search.Options = .{},
    files: []const File = &.{},
    count: usize = 0,
    /// Searched at least once.
    searched: bool = false,

    pub fn init(gpa: Allocator) Allocator.Error!Find {
        var f: Find = .{ .gpa = gpa, .arena = .init(gpa) };
        // what a Zig build writes
        try f.exclude.appendSlice(gpa, "zig-out/, .zig-cache/");
        return f;
    }

    pub fn deinit(self: *Find) void {
        self.arena.deinit();
        self.needle.deinit(self.gpa);
        if (self.replacement) |*r| r.deinit(self.gpa);
        self.include.deinit(self.gpa);
        self.exclude.deinit(self.gpa);
    }

    pub fn set(self: *Find, list: *std.ArrayList(u8), value: []const u8) Allocator.Error!void {
        list.clearRetainingCapacity();
        try list.appendSlice(self.gpa, value);
    }
};

/// Searches the project's files again for the needle; the status bar says
/// what was found, or why nothing could be.
pub fn run(fr: *Frame) Allocator.Error!void {
    const io = fr.io orelse return;
    const f = &fr.find;
    _ = f.arena.reset(.retain_capacity);
    f.files = &.{};
    f.count = 0;
    f.searched = true;
    if (f.needle.items.len == 0) return;
    const a = f.arena.allocator();
    const project = try fr.projects.get(io);
    // files may have come or gone since the last search
    project.markStale();
    const root = project.root;
    const include = try patterns(a, f.include.items);
    const exclude = try patterns(a, f.exclude.items);
    var files: std.ArrayList(File) = .empty;
    for (try project.files(io)) |path| {
        if (f.count >= max_hits) break;
        const rel = try relative(a, root, path);
        if (include.rules.len != 0 and !listed(include, rel)) continue;
        if (listed(exclude, rel)) continue;
        const text = (try textOf(fr, a, io, path)) orelse continue;
        const found = search.all(a, text, f.needle.items, f.options, max_hits - f.count) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadPattern => return fr.setStatus("Not a pattern RIPTIDE reads: see Find: Pattern"),
        };
        if (found.len == 0) continue;
        const hits = try a.alloc(Hit, found.len);
        for (found, hits) |h, *o| o.* = .{
            .line = h.line + 1,
            .column = @intCast(h.min - h.line_min + 1),
            .min = h.min,
            .max = h.max,
            .text = text[h.line_min..h.line_max],
            .start = h.min - h.line_min,
            .end = h.max - h.line_min,
        };
        try files.append(a, .{ .path = try a.dupe(u8, path), .hits = hits });
        f.count += hits.len;
    }
    f.files = files.items;
    fr.setStatus(try a.print("{d} match{s} in {d} file{s}{s}", .{ f.count, if (f.count == 1) "" else "es", files.items.len, if (files.items.len == 1) "" else "s", if (f.count >= max_hits) ", the first shown" else "" }));
}

/// The text of `path`: its document's as edited, or its file's; null for
/// a file too large or not text.
fn textOf(fr: *Frame, a: Allocator, io: Io, path: []const u8) Allocator.Error!?[]const u8 {
    if (try file_edits.openDocument(fr, a, io, path)) |d| return try d.buf.slice(a, .{ .min = 0, .max = d.buf.len() });
    const text = Io.Dir.cwd().readFileAlloc(io, path, a, .limited(max_bytes)) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return null,
    };
    if (std.mem.findScalar(u8, text[0..@min(text.len, 8000)], 0) != null) return null;
    return text;
}

/// `path` from `root`, with `/` between names.
fn relative(a: Allocator, root: []const u8, path: []const u8) Allocator.Error![]const u8 {
    const rel = if (root.len != 0 and std.mem.startsWith(u8, path, root) and path.len > root.len) path[root.len + 1 ..] else path;
    const out = try a.dupe(u8, rel);
    std.mem.replaceScalar(u8, out, '\\', '/');
    return out;
}

/// Patterns between commas or semicolons, read as a `.gitignore`'s lines.
fn patterns(a: Allocator, text: []const u8) Allocator.Error!gitignore.Ignore {
    const lines = try a.dupe(u8, text);
    for (lines) |*c| if (c.* == ',' or c.* == ';') {
        c.* = '\n';
    };
    var trimmed: std.ArrayList(u8) = .empty;
    var it = std.mem.splitScalar(u8, lines, '\n');
    while (it.next()) |l| {
        try trimmed.appendSlice(a, std.mem.trim(u8, l, " \t"));
        try trimmed.append(a, '\n');
    }
    return .parse(a, trimmed.items);
}

/// Whether `ig` names `rel` or a folder it is in.
fn listed(ig: gitignore.Ignore, rel: []const u8) bool {
    var i: usize = 0;
    while (std.mem.findScalarPos(u8, rel, i, '/')) |slash| : (i = slash + 1) {
        if (ig.match(rel[0..slash], true) orelse false) return true;
    }
    return ig.match(rel, false) orelse false;
}

/// The matches to replace: all, a file's, or one.
pub const Which = union(enum) { all, file: usize, hit: struct { file: usize, hit: usize } };

/// Replaces the matches `which` names, then searches again.
pub fn replace(fr: *Frame, arena: Allocator, which: Which) Allocator.Error!void {
    const io = fr.io orelse return;
    const f = &fr.find;
    const with = (f.replacement orelse return fr.setStatus("Type the replacement first: Replace in Files")).items;
    const files = switch (which) {
        .all => f.files,
        .file => |i| f.files[i .. i + 1],
        .hit => |w| f.files[w.file .. w.file + 1],
    };
    const paths = try arena.alloc([]const u8, files.len);
    for (files, paths) |file, *p| p.* = file.path;
    if (try file_edits.formUnsaved(fr, arena, paths, "replacement")) return;
    const panel = fr.tree.focused;
    const tab = panel.selected_tab;
    var changed: usize = 0;
    for (files) |file| {
        const doc = (try file_edits.document(fr, arena, io, file.path)) orelse continue;
        // the matches again, in the text as it is now
        const text = try doc.buf.slice(arena, .{ .min = 0, .max = doc.buf.len() });
        const found = search.all(arena, text, f.needle.items, f.options, max_hits) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadPattern => return,
        };
        var reps: std.ArrayList(rstd.text.Replacement) = .empty;
        for (found) |h| {
            if (which == .hit) {
                const want = file.hits[which.hit.hit];
                if (h.line + 1 != want.line or h.min - h.line_min + 1 != want.column) continue;
            }
            try reps.append(arena, .{ .range = .{ .min = h.min, .max = h.max }, .text = with });
        }
        if (reps.items.len != 0 and try file_edits.apply(doc, reps.items)) changed += reps.items.len;
    }
    if (tab) |t| fr.tree.focusTab(panel, t);
    fr.tree.focusPanel(panel);
    try run(fr);
    fr.setStatus(try arena.print("Replaced {d}", .{changed}));
}

/// Takes what the query row of kind `kind` was given.
pub fn answer(fr: *Frame, kind: query_bar.Kind, value: []const u8) Allocator.Error!void {
    const f = &fr.find;
    switch (kind) {
        .find_in_files => {
            try f.set(&f.needle, value);
            return run(fr);
        },
        .replace_in_files => {
            if (f.replacement == null) f.replacement = .empty;
            if (f.replacement) |*r| try f.set(r, value);
            if (!f.searched) try run(fr);
            return;
        },
        .find_include => try f.set(&f.include, value),
        .find_exclude => try f.set(&f.exclude, value),
        else => return,
    }
    if (f.searched) try run(fr);
}

/// The Find Results tab, made in the Output view's panel, or the focused
/// one, if there is none; selected, its panel focused.
fn resultsTab(fr: *Frame) Allocator.Error!*Tab {
    var it: ?*ui.panels.Panel = fr.tree.root;
    var home: ?*ui.panels.Panel = null;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        if (std.mem.eql(u8, t.view, find_view.name)) {
            fr.tree.focusTab(p, t);
            fr.tree.focusPanel(p);
            return t;
        }
        if (std.mem.eql(u8, t.view, output_view.name)) home = p;
    };
    const panel = home orelse fr.tree.focused;
    const t = try fr.tree.openTab(panel, find_view.name);
    fr.tree.focusPanel(panel);
    return t;
}

/// Runs `kind` with `regs`: a command with a string takes it as the query
/// row would; one without opens the row.
pub fn command(fr: *Frame, kind: Kind, regs: Regs, arena: Allocator) Allocator.Error!void {
    const f = &fr.find;
    switch (kind) {
        .find_in_files, .replace_in_files, .find_include, .find_exclude => {
            const q_kind: query_bar.Kind = switch (kind) {
                .find_in_files => .find_in_files,
                .replace_in_files => .replace_in_files,
                .find_include => .find_include,
                else => .find_exclude,
            };
            if (regs.string.len != 0) return answer(fr, q_kind, regs.string);
            const tab = try resultsTab(fr);
            const st = try fr.panel_frame.states.get(find_view.TabState, tab.id);
            st.query.begin(q_kind, switch (q_kind) {
                .find_in_files => f.needle.items,
                .replace_in_files => if (f.replacement) |r| r.items else "",
                .find_include => f.include.items,
                else => f.exclude.items,
            });
        },
        .toggle_find_match_case, .toggle_find_whole_word, .toggle_find_pattern => {
            const o = &f.options;
            switch (kind) {
                .toggle_find_match_case => o.match_case = !o.match_case,
                .toggle_find_whole_word => o.whole_word = !o.whole_word,
                else => o.pattern = !o.pattern,
            }
            if (f.searched) try run(fr);
        },
        .replace_all_in_files => try replace(fr, arena, .all),
        .replace_match => {
            const tab = try resultsTab(fr);
            const st = try fr.panel_frame.states.get(find_view.TabState, tab.id);
            const all = try find_view.rows(arena, f);
            if (st.cursor[1] < 1 or st.cursor[1] > all.len) return fr.setStatus("No match is selected in the Find Results view");
            const r = all[@intCast(st.cursor[1] - 1)];
            // a file's row: its matches
            try replace(fr, arena, if (r.hit) |h| .{ .hit = .{ .file = r.file, .hit = h } } else .{ .file = r.file });
        },
    }
}
