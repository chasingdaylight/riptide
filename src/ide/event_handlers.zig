//! From the designer to the code, as a double click on a control does in
//! Visual Studio: the handler of the selected control's first event (the
//! form's `load` when none is selected) is named if it has none, and opened
//! in a text tab; a function not found is written at the end of the form's
//! file of handlers, `NAME.zig` or `NAME.c` beside its own, made if it is not
//! there. C's handler may be in any of the project's C files.

const std = @import("std");
const Design = @import("../designer/Design.zig");
const file_tabs = @import("file_tabs.zig");
const files = @import("../code/files.zig");
const kinds = @import("../form/kinds.zig");
const problems = @import("problems.zig");
const syntax = @import("../code/syntax.zig");
const Frame = @import("Frame.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Language = syntax.Language;
const Signature = kinds.Signature;

/// The handler a double click goes to: its function and what it takes.
pub const Handler = struct { name: []const u8, signature: Signature };

/// Names the handler of the selected control's first event, or the form's
/// `load` with none selected, unless it has one; null where there is none,
/// the status bar saying why.
pub fn named(fr: *Frame, d: *Design, arena: Allocator, where: files.Paths) Allocator.Error!?Handler {
    const s = &d.session;
    const sel = s.selection.items.items;
    if (sel.len > 1) {
        fr.setStatus("Select one control, or none for the form");
        return null;
    }
    if (sel.len == 0) {
        const have = s.formHandler(.load);
        if (have.len != 0) return .{ .name = have, .signature = .plain };
        for (0..100) |n| {
            const name = try nameFor(arena, where.language, where.name, "", "", "load", n);
            s.setFormHandler(.load, name) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                error.Clash, error.Mismatch => continue,
                error.BadName => break,
            };
            d.changed();
            return .{ .name = name, .signature = .plain };
        }
        fr.setStatus("No name was found for the handler");
        return null;
    }
    const i = sel[0];
    const control = s.controls.items[i];
    const events = control.kind.info().events;
    if (events.len == 0) {
        fr.setStatus(try arena.print("{s} has no events", .{control.name}));
        return null;
    }
    const event = events[0];
    const have = s.handler(i, event);
    if (have.len != 0) return .{ .name = have, .signature = event.signature() };
    for (0..100) |n| {
        const name = try nameFor(arena, where.language, where.name, s.form.prefix, control.name, @tagName(event), n);
        s.setHandler(i, event, name) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Clash, error.Mismatch => continue,
            error.BadName, error.NoSuchEvent => break,
        };
        d.changed();
        return .{ .name = name, .signature = event.signature() };
    }
    fr.setStatus("No name was found for the handler");
    return null;
}

/// A new handler's name: Zig's `closeClick` (`formLoad` for the form's),
/// C's `hello_close_click` (`hello_load`), the control's name in lower case
/// without the form's `prefix`; with `n + 1` after it past the first try.
pub fn nameFor(arena: Allocator, language: Language, form: []const u8, prefix: []const u8, control: []const u8, event: []const u8, n: usize) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    switch (language) {
        .zig => {
            try out.appendSlice(arena, if (control.len != 0) control else "form");
            var up = true;
            for (event) |c| {
                if (c == '_') {
                    up = true;
                    continue;
                }
                try out.append(arena, if (up) std.ascii.toUpper(c) else c);
                up = false;
            }
        },
        .c => {
            try out.appendSlice(arena, form);
            if (control.len != 0) {
                const short = std.mem.trimStart(u8, if (prefix.len != 0 and std.mem.startsWith(u8, control, prefix)) control[prefix.len..] else control, "_");
                try out.append(arena, '_');
                for (short) |c| try out.append(arena, std.ascii.toLower(c));
            }
            try out.print(arena, "_{s}", .{event});
        },
    }
    if (n != 0) try out.print(arena, "{d}", .{n + 1});
    return out.items;
}

fn isWord(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_';
}

/// Where the function `name` is defined in `text`, at its name: after
/// `fn ` in Zig, and in C at the start of a line, its parameters followed
/// by a brace.
pub fn findDefinition(language: Language, text: []const u8, name: []const u8) ?usize {
    var from: usize = 0;
    while (std.mem.findPos(u8, text, from, name)) |i| : (from = i + name.len) {
        const end = i + name.len;
        if (i > 0 and isWord(text[i - 1])) continue;
        if (end >= text.len or text[end] != '(') continue;
        switch (language) {
            .zig => if (std.mem.endsWith(u8, text[0..i], "fn ")) return i,
            .c => {
                const line = if (std.mem.findScalarLast(u8, text[0..i], '\n')) |nl| nl + 1 else 0;
                if (text[line] == ' ' or text[line] == '\t' or text[line] == '#') continue;
                const close = std.mem.findScalarPos(u8, text, end, ')') orelse continue;
                const rest = std.mem.trimStart(u8, text[close + 1 ..], " \t\r\n");
                if (rest.len != 0 and rest[0] == '{') return i;
            },
        }
    }
    return null;
}

/// The text a new file of handlers starts with.
pub fn header(arena: Allocator, language: Language, stem: []const u8) Allocator.Error![]const u8 {
    return switch (language) {
        .zig => arena.print("//! The handlers of the form {s}.\n\n" ++ zig_import, .{stem}),
        .c => arena.print("// The handlers of the form {s}.\n#include \"{s}.form.h\"\n", .{ stem, stem }),
    };
}

const zig_import = "const riptide_form = @import(\"riptide_form.zig\");\n";

/// The function `name` of `signature`, empty, after a blank line.
pub fn stub(arena: Allocator, language: Language, name: []const u8, signature: Signature) Allocator.Error![]const u8 {
    return switch (language) {
        .zig => switch (signature) {
            .plain => arena.print("\npub fn {s}(form: *riptide_form.Instance) void {{\n    _ = form;\n}}\n", .{name}),
            .close => arena.print("\npub fn {s}(form: *riptide_form.Instance) bool {{\n    _ = form;\n    return true;\n}}\n", .{name}),
            .key => arena.print("\npub fn {s}(form: *riptide_form.Instance, key: u16) bool {{\n    _ = form;\n    _ = key;\n    return false;\n}}\n", .{name}),
            .character => arena.print("\npub fn {s}(form: *riptide_form.Instance, character: u16) bool {{\n    _ = form;\n    _ = character;\n    return false;\n}}\n", .{name}),
        },
        .c => switch (signature) {
            .plain => arena.print("\nvoid {s}(RiptideForm *form) {{\n    (void)form;\n}}\n", .{name}),
            .close => arena.print("\nbool {s}(RiptideForm *form) {{\n    (void)form;\n    return true;\n}}\n", .{name}),
            .key => arena.print("\nbool {s}(RiptideForm *form, UINT key) {{\n    (void)form;\n    (void)key;\n    return false;\n}}\n", .{name}),
            .character => arena.print("\nbool {s}(RiptideForm *form, WCHAR character) {{\n    (void)form;\n    (void)character;\n    return false;\n}}\n", .{name}),
        },
    };
}

/// The edit that puts `h` at the end of `text`, the file of handlers of
/// the form `stem`: its start, and where the function's body begins in
/// the text after.
pub fn addition(arena: Allocator, language: Language, text: []const u8, stem: []const u8, h: Handler) Allocator.Error!struct { text: []const u8, body: usize } {
    var out: std.ArrayList(u8) = .empty;
    if (std.mem.trim(u8, text, " \t\r\n").len == 0) {
        try out.appendSlice(arena, try header(arena, language, stem));
    } else {
        if (text[text.len - 1] != '\n') try out.append(arena, '\n');
        // Zig's handlers take the instance from the standard file
        if (language == .zig and std.mem.find(u8, text, "riptide_form") == null) try out.appendSlice(arena, "\n" ++ zig_import);
    }
    const s = try stub(arena, language, h.name, h.signature);
    const brace = std.mem.find(u8, s, "{\n") orelse s.len - 2;
    const body = text.len + out.items.len + brace + 2;
    try out.appendSlice(arena, s);
    return .{ .text = out.items, .body = body };
}

/// `PATH:LINE:COL` of byte `at` of `text`, for `find_code_location`.
fn location(arena: Allocator, file: []const u8, text: []const u8, at: usize) Allocator.Error![]const u8 {
    const line = std.mem.countScalar(u8, text[0..at], '\n') + 1;
    const start = if (std.mem.findScalarLast(u8, text[0..at], '\n')) |nl| nl + 1 else 0;
    return arena.print("{s}:{d}:{d}", .{ file, line, at - start + 1 });
}

/// The text of `file`: its document's if it is open, else what is on disk;
/// null where it cannot be read.
fn textOf(fr: *Frame, io: Io, arena: Allocator, file: []const u8) Allocator.Error!?[]const u8 {
    if (fr.documents.find(try problems.openPath(fr, arena, file))) |d| return try d.buf.slice(arena, .{ .min = 0, .max = d.buf.len() });
    return Io.Dir.cwd().readFileAlloc(io, file, arena, .limited(1 << 24)) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => null,
    };
}

/// Goes from the form of `d` to the handler of its selected control's
/// first event, naming it and writing it where there is none.
pub fn go(fr: *Frame, d: *Design, arena: Allocator) Allocator.Error!void {
    const where = d.where orelse return fr.setStatus("Save the form first: it has no file yet");
    const io = fr.io orelse return;
    const h = (try named(fr, d, arena, where)) orelse return;
    // beside the form's own file, written as it is
    const form_file = where.paths[0];
    const ending: []const u8 = if (where.language == .zig) ".form.zig" else ".form.c";
    const own = try arena.print("{s}.{t}", .{ form_file[0 .. form_file.len - @min(ending.len, form_file.len)], where.language });
    var places: std.ArrayList([]const u8) = .empty;
    try places.append(arena, own);
    if (where.language == .c) if (fr.projects.current != null) {
        const p = try fr.projects.get(io);
        for (try p.files(io)) |f| if (std.ascii.endsWithIgnoreCase(f, ".c") and !files.isFormFile(f)) try places.append(arena, f);
    };
    for (places.items) |file| {
        const text = (try textOf(fr, io, arena, file)) orelse continue;
        const at = findDefinition(where.language, text, h.name) orelse continue;
        return fr.queue.push("find_code_location", .{ .string = try location(arena, file, text, at) });
    }
    const found = fr.documents.find(try problems.openPath(fr, arena, own));
    // a file of handlers not there yet is made
    const doc = found orelse (fr.documents.open(io, own) catch |err| switch (err) {
        error.FileNotFound => fr.documents.adopt(own, try fr.documents.gpa.dupe(u8, "")),
        else => err,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return fr.setStatus(try arena.print("Could not read {s}", .{own})),
    };
    try file_tabs.openFile(fr, doc.path);
    const text = try doc.buf.slice(arena, .{ .min = 0, .max = doc.buf.len() });
    const add = try addition(arena, where.language, text, where.stem, h);
    doc.buf.edit(&.{.{ .range = .{ .min = text.len, .max = text.len }, .text = add.text }}, null, 0, .other) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // not met: an empty range at the end is in the text
        error.RangeOutsideText, error.RangesOverlap => return,
    };
    const after = try doc.buf.slice(arena, .{ .min = 0, .max = doc.buf.len() });
    const line_end = std.mem.findScalarPos(u8, after, add.body, '\n') orelse after.len;
    try fr.queue.push("find_code_location", .{ .string = try location(arena, doc.path, after, line_end) });
}
