//! The tools of Claude Code's `ide` server (#464), by the names and shapes
//! of VS Code's extension as claudecode.nvim's `PROTOCOL.md` gives them:
//! each answers JSON text, or a word (`TAB_CLOSED`). Of these the CLI shows
//! only `getDiagnostics` to the model; the rest serve its own interface.
//! `executeCode`, for notebooks, is not offered.
const std = @import("std");
const rstd = @import("rstd");
const Frame = @import("../Frame.zig");
const editor_tools = @import("editor_tools.zig");
const ide_diffs = @import("ide_diffs.zig");
const ide_files = @import("ide_files.zig");
const ide_selection = @import("ide_selection.zig");
const problems = @import("../problems.zig");
const project_mod = @import("../../project/__root__.zig");
const tools = @import("tools.zig");

const Allocator = std.mem.Allocator;
const Server = rstd.mcp.Server;
const Tool = Server.Tool;
const Reply = tools.Reply;
const fileUri = rstd.lsp.types.fileUri;
const path = std.Io.Dir.path;

const file_path_schema =
    \\{"type":"object","properties":{"filePath":{"type":"string","description":"The file's absolute path."}},"required":["filePath"],"additionalProperties":false}
;

pub const list = [_]Tool{
    .{
        .name = "openFile",
        .description = "Opens a file in RIPTIDE, selecting from startText to endText where they are given.",
        .read_only = false,
        .input_schema =
        \\{"type":"object","properties":{"filePath":{"type":"string"},"preview":{"type":"boolean"},"startText":{"type":"string"},"endText":{"type":"string"},"selectToEndOfLine":{"type":"boolean"},"makeFrontmost":{"type":"boolean"}},"required":["filePath"],"additionalProperties":false}
        ,
    },
    .{
        .name = "openDiff",
        .description = "Shows a proposed change of a file in RIPTIDE and waits for the user to accept or reject it.",
        .read_only = false,
        .input_schema =
        \\{"type":"object","properties":{"old_file_path":{"type":"string"},"new_file_path":{"type":"string"},"new_file_contents":{"type":"string"},"tab_name":{"type":"string"}},"required":["old_file_path","new_file_path","new_file_contents","tab_name"],"additionalProperties":false}
        ,
    },
    .{ .name = "getCurrentSelection", .description = "The selection of the text tab that had the focus last." },
    .{ .name = "getLatestSelection", .description = "The selection last sent." },
    .{ .name = "getOpenEditors", .description = "The files open in RIPTIDE's tabs." },
    .{ .name = "getWorkspaceFolders", .description = "The project's folder." },
    .{
        .name = "getDiagnostics",
        .description = "Get language diagnostics from RIPTIDE: the build's errors and warnings, the language servers' diagnostics and the analysis's findings, for one file or all.",
        .input_schema =
        \\{"type":"object","properties":{"uri":{"type":"string","description":"The file's URI or path to get diagnostics for; all files when left out."}},"additionalProperties":false}
        ,
    },
    .{ .name = "checkDocumentDirty", .description = "Whether a file open in RIPTIDE has changes not saved.", .input_schema = file_path_schema },
    .{ .name = "saveDocument", .description = "Saves a file open in RIPTIDE; asks the user first in RIPTIDE when it has changes not saved.", .read_only = false, .input_schema = file_path_schema },
    .{
        .name = "close_tab",
        .description = "Closes the diff tab of a name openDiff was given.",
        .read_only = false,
        .input_schema =
        \\{"type":"object","properties":{"tab_name":{"type":"string"}},"required":["tab_name"],"additionalProperties":false}
        ,
    },
    .{ .name = "closeAllDiffTabs", .description = "Closes the diff tabs openDiff opened.", .read_only = false },
};

pub fn answer(fr: *Frame, arena: Allocator, req: tools.Request) Allocator.Error!Reply {
    const name = req.call.name;
    var args: tools.Args = .{ .v = req.call.arguments };
    if (std.mem.eql(u8, name, "getCurrentSelection")) {
        const sel = try ide_selection.current(fr, arena) orelse return tools.json(arena, .{ .success = false, .message = "No active editor found" });
        return selected(arena, sel);
    }
    if (std.mem.eql(u8, name, "getLatestSelection")) {
        const latest = fr.claude_ide.latest orelse return tools.json(arena, .{ .success = false, .message = "No selection available" });
        const parsed = std.json.parseFromSliceLeaky(ide_selection.Selected, arena, latest, .{}) catch return tools.fail("The selection kept could not be read");
        return selected(arena, parsed);
    }
    if (std.mem.eql(u8, name, "getOpenEditors")) return openEditors(fr, arena);
    if (std.mem.eql(u8, name, "getWorkspaceFolders")) return workspaceFolders(fr, arena);
    if (std.mem.eql(u8, name, "getDiagnostics")) {
        const uri = args.string("uri");
        if (try args.failure(arena)) |f| return f;
        const want: ?[]const u8 = if (uri) |u| try pathOf(fr, arena, u) orelse return tools.fail("uri is not a file: URI or a file's path") else null;
        return diagnostics(fr, arena, want);
    }
    if (try ide_files.answer(fr, arena, req)) |r| return r;
    if (try ide_diffs.answer(fr, arena, req)) |r| return r;
    return tools.fail(try arena.print("No tool {s}", .{name}));
}

fn selected(arena: Allocator, sel: ide_selection.Selected) Allocator.Error!Reply {
    return tools.json(arena, .{ .success = true, .text = sel.text, .filePath = sel.filePath, .fileUrl = sel.fileUrl, .selection = sel.selection });
}

const Editor = struct {
    uri: []const u8,
    isActive: bool,
    label: []const u8,
    languageId: ?[]const u8,
    isDirty: bool,
};

fn openEditors(fr: *Frame, arena: Allocator) Allocator.Error!Reply {
    const files = (try editor_tools.openFiles(fr, arena)).files;
    const out = try arena.alloc(Editor, files.len);
    for (files, out) |f, *o| o.* = .{
        .uri = try fileUri(arena, f.path),
        .isActive = f.focused,
        .label = path.basename(f.path),
        .languageId = f.language,
        .isDirty = f.unsaved,
    };
    return tools.json(arena, .{ .tabs = out });
}

const Folder = struct { name: []const u8, uri: []const u8, path: []const u8 };

fn workspaceFolders(fr: *Frame, arena: Allocator) Allocator.Error!Reply {
    const p = if (fr.projects.current) |*p| p else return tools.json(arena, .{ .success = true, .folders = [0]Folder{}, .rootPath = @as(?[]const u8, null) });
    const folder: Folder = .{ .name = path.basename(p.root), .uri = try fileUri(arena, p.root), .path = p.root };
    return tools.json(arena, .{ .success = true, .folders = [1]Folder{folder}, .rootPath = p.root });
}

const Position = ide_selection.Position;

const Diagnostic = struct {
    message: []const u8,
    severity: []const u8,
    range: struct { start: Position, end: Position },
    source: []const u8,
};

const FileDiagnostics = struct { uri: []const u8, diagnostics: std.ArrayList(Diagnostic) };

const file_scheme = "file://";

/// The path `uri` names. Claude Code itself writes `file://` and the path as
/// it is, `file://C:\src\a.zig` (#721), and its model a true URI, or a path,
/// also from the project's folder. Null for another scheme.
fn pathOf(fr: *Frame, arena: Allocator, uri: []const u8) Allocator.Error!?[]const u8 {
    const has_scheme = std.ascii.startsWithIgnoreCase(uri, file_scheme);
    const rest = if (has_scheme) uri[file_scheme.len..] else uri;
    if (rest.len > 1 and std.ascii.isAlphabetic(rest[0]) and rest[1] == ':') return rest;
    if (has_scheme) return rstd.lsp.types.pathFromUri(arena, uri);
    if (uri.len == 0 or std.mem.find(u8, uri, "://") != null) return null;
    if (path.isAbsolute(uri)) return uri;
    const p = if (fr.projects.current) |*p| p else return uri;
    return try path.join(arena, &.{ p.root, uri });
}

/// The Problems view's entries by file, for one file or all; lines and
/// characters 0-based (bytes, as the problems count them). Each file's URI
/// is in Claude Code's own form: it takes `file://` off and compares the
/// rest with the file's path.
fn diagnostics(fr: *Frame, arena: Allocator, want: ?[]const u8) Allocator.Error!Reply {
    var files: std.ArrayList(FileDiagnostics) = .empty;
    var paths: std.ArrayList([]const u8) = .empty;
    for (try problems.list(fr)) |pr| {
        if (want) |w| if (!project_mod.CompileCommands.samePath(w, pr.path)) continue;
        const i = for (paths.items, 0..) |p, i| {
            if (project_mod.CompileCommands.samePath(p, pr.path)) break i;
        } else blk: {
            try paths.append(arena, pr.path);
            try files.append(arena, .{ .uri = try std.mem.concat(arena, u8, &.{ file_scheme, pr.path }), .diagnostics = .empty });
            break :blk files.items.len - 1;
        };
        const line = pr.line -| 1;
        const start: Position = .{ .line = line, .character = pr.column -| 1 };
        try files.items[i].diagnostics.append(arena, .{
            .message = pr.message,
            .severity = switch (pr.severity) {
                .@"error" => "Error",
                .warning => "Warning",
                .note => "Information",
            },
            .range = .{ .start = start, .end = if (pr.end_column > pr.column) .{ .line = line, .character = pr.end_column - 1 } else start },
            .source = pr.source,
        });
    }
    const Out = struct { uri: []const u8, diagnostics: []const Diagnostic };
    const out = try arena.alloc(Out, files.items.len);
    for (files.items, out) |f, *o| o.* = .{ .uri = f.uri, .diagnostics = f.diagnostics.items };
    return tools.json(arena, out);
}

test {
    _ = @import("_test/ide_tools.zig");
}
