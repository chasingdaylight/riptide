//! The editor's tools on RIPTIDE's MCP server (#461), read-only: the open
//! files, the focused text tab's selections, the Problems view's entries
//! and the project. Each answers JSON text. The selected text of a file
//! that the project's `.gitignore` files or Find in Files' exclusions name
//! is left out, as VS Code's extension leaves out excluded files' text.
const std = @import("std");
const rstd = @import("rstd");
const Frame = @import("../Frame.zig");
const problems = @import("../problems.zig");
const reference = @import("reference.zig");
const text_view = @import("../text_view.zig");
const designer_view = @import("../designer_view.zig");
const panels = @import("../../ui/panels/__root__.zig");
const syntax = @import("../../syntax/__root__.zig");
const project_mod = @import("../../project/__root__.zig");
const Answer = @import("tools.zig").Answer;

const Allocator = std.mem.Allocator;
const Server = rstd.mcp.Server;
const Tool = Server.Tool;
const Buffer = rstd.text.Buffer;
const samePath = project_mod.CompileCommands.samePath;

/// The most of a selection's text given; the rest is cut off.
pub const max_selected = 64 << 10;

pub const list = [_]Tool{
    .{ .name = "get_open_files", .description = "The files open in RIPTIDE's text and designer tabs: each one's path, language, view, whether it has changes not saved, and whether it is the tab of its kind that had the focus last." },
    .{ .name = "get_selection", .description = "The file of RIPTIDE's text tab that had the focus last, and its selections: where each starts and ends (lines and columns 1-based, columns in characters) and the selected text. The text of a file that the project's .gitignore files or Find in Files' exclusions name is left out." },
    .{
        .name = "get_diagnostics",
        .description = "RIPTIDE's Problems view, for one file or all: the build's errors and warnings, the language servers' diagnostics and the analysis's findings, each with its path, line, column (1-based, in bytes), severity, message and source.",
        .input_schema =
        \\{"type":"object","properties":{"path":{"type":"string","description":"A file's path, absolute or from the project's folder; all files when left out."}},"additionalProperties":false}
        ,
    },
    .{ .name = "get_project", .description = "RIPTIDE's project: its folder and name, the build's steps, the steps that build, run and test, and the build's configurations with the current one." },
};

/// The answer of the tool `call` names, if it is one of these.
pub fn answer(fr: *Frame, arena: Allocator, call: Server.Call) Allocator.Error!?Answer {
    const name = call.name;
    if (std.mem.eql(u8, name, "get_open_files")) return try json(arena, try openFiles(fr, arena));
    if (std.mem.eql(u8, name, "get_selection")) return try json(arena, try selection(fr, arena));
    if (std.mem.eql(u8, name, "get_diagnostics")) {
        const p = Server.field(call.arguments, "path");
        const want: ?[]const u8 = if (p) |v| switch (v) {
            .string => |s| s,
            else => return .{ .text = "path is a string", .is_error = true },
        } else null;
        return try json(arena, try diagnostics(fr, arena, want));
    }
    if (std.mem.eql(u8, name, "get_project")) return try json(arena, project(fr));
    return null;
}

fn json(arena: Allocator, value: anytype) Allocator.Error!Answer {
    return .{ .text = try std.json.Stringify.valueAlloc(arena, value, .{}) };
}

pub const OpenFile = struct {
    path: []const u8,
    language: ?[]const u8,
    view: []const u8,
    unsaved: bool,
    focused: bool,
};

pub fn openFiles(fr: *Frame, arena: Allocator) Allocator.Error!struct { files: []const OpenFile } {
    var out: std.ArrayList(OpenFile) = .empty;
    var it: ?*panels.Panel = fr.tree.root;
    while (it) |p| : (it = p.nextPre(fr.tree.root)) for (p.tabs.items) |t| {
        const text = std.mem.eql(u8, t.view, text_view.name);
        const design = std.mem.eql(u8, t.view, designer_view.name);
        if (!text and !design) continue;
        const unsaved = if (text)
            if (fr.documents.find(t.expr)) |d| d.buf.isModified() else false
        else if (fr.designs.find(t.expr)) |e| if (e.design()) |d| d.dirty() else false else false;
        try out.append(arena, .{
            .path = t.expr,
            .language = if (syntax.Language.fromPath(t.expr)) |l| @tagName(l) else null,
            .view = if (text) "text" else "designer",
            .unsaved = unsaved,
            .focused = t.id == if (text) fr.last_text_tab else fr.last_design_tab,
        });
    };
    return .{ .files = out.items };
}

const Place = struct { line: u64, column: u64 };

const Selected = struct {
    start: Place,
    end: Place,
    /// Null where the file's text is left out.
    text: ?[]const u8,
    truncated: bool = false,
};

const SelectionAnswer = struct {
    path: ?[]const u8,
    excluded: bool = false,
    /// The selection the cursor keys move, an index into `selections`.
    primary: usize = 0,
    selections: []const Selected = &.{},
};

fn selection(fr: *Frame, arena: Allocator) Allocator.Error!SelectionAnswer {
    const t = fr.textTab(fr.last_text_tab) orelse return .{ .path = null };
    const d = fr.documents.find(t.expr) orelse return .{ .path = t.expr };
    const excluded = try isExcluded(fr, arena, t.expr);
    const buf = &d.buf;
    const out = try arena.alloc(Selected, buf.selections.items.len);
    for (buf.selections.items, out) |sel, *o| {
        const r = sel.range();
        const cut = r.max - r.min > max_selected;
        o.* = .{
            .start = place(buf, r.min),
            .end = place(buf, r.max),
            .text = if (excluded) null else try buf.slice(arena, .{ .min = r.min, .max = if (cut) r.min + max_selected else r.max }),
            .truncated = cut and !excluded,
        };
    }
    return .{ .path = t.expr, .excluded = excluded, .primary = buf.primary, .selections = out };
}

/// `offset` as a line and a column of characters, both 1-based.
fn place(buf: *const Buffer, offset: u64) Place {
    const p = buf.pointOf(offset);
    var chars: u64 = 0;
    var at = buf.lineStart(p.row);
    const end = at + p.column;
    while (at < end) : (at += 1) {
        if (buf.byteAt(at) & 0xc0 != 0x80) chars += 1;
    }
    return .{ .line = p.row + 1, .column = chars + 1 };
}

/// Whether `file` is in the project's folder and its `.gitignore` files or
/// Find in Files' exclusions name it.
pub fn isExcluded(fr: *Frame, arena: Allocator, file: []const u8) Allocator.Error!bool {
    const p = if (fr.projects.current) |*p| p else return false;
    const rel = try reference.relative(arena, p.root, file);
    if (std.Io.Dir.path.isAbsolute(rel)) return false;
    if (try fr.find.excludes(arena, rel)) return true;
    const io = fr.io orelse return false;
    var dir = std.Io.Dir.cwd().openDir(io, p.root, .{}) catch return false;
    defer dir.close(io);
    return rstd.text.gitignore.ignoredIn(arena, io, dir, rel);
}

const Diagnostic = struct {
    path: []const u8,
    line: u32,
    column: u32,
    severity: []const u8,
    message: []const u8,
    source: []const u8,
};

fn diagnostics(fr: *Frame, arena: Allocator, want: ?[]const u8) Allocator.Error!struct { diagnostics: []const Diagnostic } {
    const root = if (fr.projects.current) |*p| p.root else "";
    const full: ?[]const u8 = if (want) |w|
        if (std.Io.Dir.path.isAbsolute(w) or root.len == 0) w else try std.Io.Dir.path.join(arena, &.{ root, w })
    else
        null;
    var out: std.ArrayList(Diagnostic) = .empty;
    for (try problems.list(fr)) |pr| {
        if (full) |f| if (!samePath(f, pr.path)) continue;
        try out.append(arena, .{
            .path = pr.path,
            .line = pr.line,
            .column = pr.column,
            .severity = @tagName(pr.severity),
            .message = pr.message,
            .source = pr.source,
        });
    }
    return .{ .diagnostics = out.items };
}

const ProjectAnswer = struct {
    folder: ?[]const u8,
    name: ?[]const u8 = null,
    /// `listed`, `listing`, `none` (no build.zig, or not asked) or `failed`.
    steps_state: []const u8 = "none",
    steps: []const project_mod.steps.Step = &.{},
    build_step: []const u8 = "",
    run_step: []const u8 = "",
    test_step: []const u8 = "",
    configurations: []const project_mod.configurations.Configuration = &.{},
    current_configuration: []const u8 = "",
};

fn project(fr: *Frame) ProjectAnswer {
    const p = if (fr.projects.current) |*p| p else return .{ .folder = null };
    const s = &p.settings;
    var a: ProjectAnswer = .{
        .folder = p.root,
        .name = p.name,
        .steps_state = @tagName(p.steps),
        .build_step = s.buildStep(),
        .run_step = s.run_step,
        .test_step = s.test_step,
        .configurations = s.configurations,
        .current_configuration = s.current_configuration,
    };
    switch (p.steps) {
        .listed => |l| a.steps = l,
        else => {},
    }
    return a;
}

test {
    _ = @import("_test/editor_tools.zig");
}
