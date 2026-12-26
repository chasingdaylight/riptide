//! A package's manifest: one package at one version, as config text
//! (`packages/NAME/VERSION.riptide_package` in the index): where its file
//! is for each platform, its SHA-256 and size, and what it gives, a
//! language server, a theme, a font, a terminal profile or clang-tidy
//! (`docs/design.md`, "Packages").

const std = @import("std");
const metadesk = @import("rstd").metadesk;
const rules = @import("rules.zig");

const Allocator = std.mem.Allocator;
const Node = metadesk.Node;
const Version = std.SemanticVersion;

const Manifest = @This();

/// The ending of a manifest's file.
pub const file_ending = ".riptide_package";

pub const Format = enum { zip, file };

/// The package's file for one platform.
pub const Download = struct {
    /// Zig's names: `x86_64-windows`; or `any`, for a file that is not a program.
    platform: []const u8,
    /// `https://` only.
    url: []const u8,
    sha256: [32]u8,
    size: u64,
    format: Format,
};

pub const LanguageServer = struct {
    language: []const u8,
    /// Without their dots: `zig`.
    file_endings: []const []const u8,
    /// The program, a path in the package's folder.
    command: []const u8,
    arguments: []const []const u8 = &.{},
};

pub const Theme = struct {
    title: []const u8,
    /// The theme file, a path in the package's folder.
    file: []const u8,
};

pub const Font = struct {
    /// The font file, a path in the package's folder.
    file: []const u8,
};

/// A variable of a program's environment.
pub const Variable = struct { name: []const u8, value: []const u8 };

/// A profile of the Terminal view (#692).
pub const TerminalProfile = struct {
    name: []const u8,
    /// The program, a path in the package's folder.
    command: []const u8,
    arguments: []const []const u8 = &.{},
    /// Added to the environment, or replacing its variables (#815).
    environment: []const Variable = &.{},
};

/// The program of the project analysis's C checks (#819).
pub const ClangTidy = struct {
    /// The program, a path in the package's folder.
    command: []const u8,
};

name: []const u8,
/// As written, which is the manifest's file name.
version_text: []const u8,
version: Version,
title: []const u8,
description: []const u8 = "",
homepage: []const u8 = "",
license: []const u8,
/// The oldest RIPTIDE that reads the manifest.
riptide: Version,
downloads: []const Download,
language_server: ?LanguageServer = null,
theme: ?Theme = null,
font: ?Font = null,
terminal_profile: ?TerminalProfile = null,
clang_tidy: ?ClangTidy = null,

/// Why a manifest cannot be read, and where.
pub const Problem = struct {
    /// From 1; 0 when it is about the whole file.
    line: u32 = 0,
    message: []const u8,
};

pub const Result = union(enum) {
    ok: Manifest,
    bad: Problem,
};

/// The download for `platform`, else the one for any; null when the
/// package has neither.
pub fn download(self: *const Manifest, platform: []const u8) ?Download {
    for (self.downloads) |d| if (std.mem.eql(u8, d.platform, platform)) return d;
    for (self.downloads) |d| if (std.mem.eql(u8, d.platform, rules.any_platform)) return d;
    return null;
}

/// The kind of what the package gives, as the view names it.
pub fn kindName(self: *const Manifest) []const u8 {
    if (self.language_server != null) return "language server";
    if (self.theme != null) return "theme";
    if (self.font != null) return "font";
    if (self.terminal_profile != null) return "terminal profile";
    if (self.clang_tidy != null) return "static analysis";
    return "package";
}

/// The manifest of `text`, its strings in `arena`.
pub fn read(arena: Allocator, text: []const u8) Allocator.Error!Result {
    var r: Reader = .{ .arena = arena, .text = text };
    const m = r.manifest() catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Bad => return .{ .bad = r.problem },
    };
    return .{ .ok = m };
}

const Reader = struct {
    arena: Allocator,
    text: []const u8,
    problem: Problem = .{ .message = "" },

    const Error = error{ Bad, OutOfMemory };

    fn fail(self: *Reader, offset: ?usize, comptime fmt: []const u8, args: anytype) Error {
        self.problem = .{
            .line = if (offset) |o| lineOf(self.text, o) else 0,
            .message = try self.arena.print(fmt, args),
        };
        return error.Bad;
    }

    fn manifest(self: *Reader) Error!Manifest {
        const parsed = try metadesk.parseText(self.arena, "", self.text);
        for (parsed.msgs) |m| if (m.kind == .err) return self.fail(m.offset, "{s}", .{m.string});
        var pkg: ?*Node = null;
        var it = parsed.root.first;
        while (it) |n| : (it = n.next) {
            if (!std.mem.eql(u8, n.string, "package")) continue;
            if (pkg != null) return self.fail(n.offset, "more than one package; a manifest holds one", .{});
            pkg = n;
        }
        const p = pkg orelse return self.fail(null, "no package", .{});
        const name = try self.required(p, "name");
        if (!rules.isName(name)) return self.fail(at(p, "name"), "the name \"{s}\" is not lowercase letters, digits and -, beginning with a letter, at most {d}", .{ name, rules.max_name });
        const version_text = try self.required(p, "version");
        const riptide_text = try self.required(p, "riptide");
        var m: Manifest = .{
            .name = name,
            .version_text = version_text,
            .version = Version.parse(version_text) catch return self.fail(at(p, "version"), "the version \"{s}\" is not MAJOR.MINOR.PATCH", .{version_text}),
            .title = try self.required(p, "title"),
            .description = try self.optional(p, "description") orelse "",
            .homepage = try self.optional(p, "homepage") orelse "",
            .license = try self.required(p, "license"),
            .riptide = Version.parse(riptide_text) catch return self.fail(at(p, "riptide"), "riptide: \"{s}\" is not MAJOR.MINOR.PATCH", .{riptide_text}),
            .downloads = try self.downloads(p),
        };
        if (p.childFromString("language_server")) |n| m.language_server = try self.languageServer(n);
        if (p.childFromString("theme")) |n| m.theme = try self.theme(n);
        if (p.childFromString("font")) |n| m.font = .{ .file = try self.path(n, "file") };
        if (p.childFromString("terminal_profile")) |n| m.terminal_profile = try self.terminalProfile(n);
        if (p.childFromString("clang_tidy")) |n| m.clang_tidy = .{ .command = try self.path(n, "command") };
        if (m.language_server == null and m.theme == null and m.font == null and m.terminal_profile == null and m.clang_tidy == null) return self.fail(p.offset, "it gives nothing: no language_server, theme, font, terminal_profile or clang_tidy", .{});
        return m;
    }

    fn downloads(self: *Reader, p: *const Node) Error![]const Download {
        var out: std.ArrayList(Download) = .empty;
        var it = p.first;
        while (it) |n| : (it = n.next) {
            if (!std.mem.eql(u8, n.string, "download")) continue;
            const d = try self.oneDownload(n);
            for (out.items) |o| if (std.mem.eql(u8, o.platform, d.platform)) return self.fail(n.offset, "a second download for {s}", .{d.platform});
            try out.append(self.arena, d);
        }
        if (out.items.len == 0) return self.fail(p.offset, "no download", .{});
        return out.items;
    }

    fn oneDownload(self: *Reader, n: *const Node) Error!Download {
        const platform = try self.required(n, "platform");
        if (!rules.isPlatform(platform)) return self.fail(at(n, "platform"), "the platform \"{s}\" is neither ARCH-OS, as x86_64-windows, nor any", .{platform});
        const url = try self.required(n, "url");
        if (!rules.isHttpsUrl(url)) return self.fail(at(n, "url"), "the url \"{s}\" is not https://HOST/PATH", .{url});
        const hash_text = try self.required(n, "sha256");
        const sha256 = rules.parseSha256(hash_text) orelse return self.fail(at(n, "sha256"), "sha256 is not 64 hexadecimal digits", .{});
        const size_text = try self.required(n, "size");
        const size = std.fmt.parseInt(u64, size_text, 10) catch return self.fail(at(n, "size"), "the size \"{s}\" is not a number of bytes", .{size_text});
        if (size == 0) return self.fail(at(n, "size"), "the size is 0", .{});
        const format_text = try self.required(n, "format");
        const format = std.meta.stringToEnum(Format, format_text) orelse return self.fail(at(n, "format"), "the format \"{s}\" is neither zip nor file", .{format_text});
        return .{ .platform = platform, .url = url, .sha256 = sha256, .size = size, .format = format };
    }

    fn languageServer(self: *Reader, n: *const Node) Error!LanguageServer {
        const language = try self.required(n, "language");
        if (!rules.isName(language)) return self.fail(at(n, "language"), "the language \"{s}\" is not lowercase letters, digits and -", .{language});
        const endings = try self.list(n, "file_endings");
        if (endings.len == 0) return self.fail(n.offset, "no file_endings", .{});
        for (endings) |e| if (!rules.isFileEnding(e)) return self.fail(at(n, "file_endings"), "the file ending \"{s}\" is not letters and digits, without its dot", .{e});
        return .{
            .language = language,
            .file_endings = endings,
            .command = try self.path(n, "command"),
            .arguments = try self.list(n, "arguments"),
        };
    }

    fn theme(self: *Reader, n: *const Node) Error!Theme {
        return .{ .title = try self.required(n, "title"), .file = try self.path(n, "file") };
    }

    fn terminalProfile(self: *Reader, n: *const Node) Error!TerminalProfile {
        return .{
            .name = try self.required(n, "name"),
            .command = try self.path(n, "command"),
            .arguments = try self.list(n, "arguments"),
            .environment = try self.variables(n, "environment"),
        };
    }

    /// A field's children as variables, `NAME: "value"`; none when it is missing.
    fn variables(self: *Reader, n: *const Node, field: []const u8) Error![]const Variable {
        const f = n.childFromString(field) orelse return &.{};
        var out: std.ArrayList(Variable) = .empty;
        var it = f.first;
        while (it) |c| : (it = c.next) {
            if (!rules.isVariable(c.string)) return self.fail(c.offset, "{s}: \"{s}\" is not a variable's name, letters, digits and _", .{ field, c.string });
            const value = c.first orelse return self.fail(c.offset, "{s}: {s} has no value", .{ field, c.string });
            try out.append(self.arena, .{ .name = c.string, .value = try metadesk.escape.raw(self.arena, value.string) });
        }
        return out.items;
    }

    /// A required field that is a path in the package's folder.
    fn path(self: *Reader, n: *const Node, field: []const u8) Error![]const u8 {
        const v = try self.required(n, field);
        if (!rules.isInnerPath(v)) return self.fail(at(n, field), "{s}: \"{s}\" is not a path inside the package's folder", .{ field, v });
        return v;
    }

    fn required(self: *Reader, n: *const Node, field: []const u8) Error![]const u8 {
        const v = try self.optional(n, field) orelse return self.fail(n.offset, "{s} has no {s}", .{ n.string, field });
        if (v.len == 0) return self.fail(at(n, field), "{s} is empty", .{field});
        return v;
    }

    fn optional(self: *Reader, n: *const Node, field: []const u8) Allocator.Error!?[]const u8 {
        const f = n.childFromString(field) orelse return null;
        const v = f.first orelse return null;
        return try metadesk.escape.raw(self.arena, v.string);
    }

    /// The strings of a field's children; none when it is missing.
    fn list(self: *Reader, n: *const Node, field: []const u8) Allocator.Error![]const []const u8 {
        const f = n.childFromString(field) orelse return &.{};
        var out: std.ArrayList([]const u8) = .empty;
        var it = f.first;
        while (it) |c| : (it = c.next) try out.append(self.arena, try metadesk.escape.raw(self.arena, c.string));
        return out.items;
    }
};

fn lineOf(text: []const u8, offset: usize) u32 {
    const end = @min(offset, text.len);
    return @intCast(std.mem.countScalar(u8, text[0..end], '\n') + 1);
}

/// Where `n`'s field is, or `n` when it has none.
fn at(n: *const Node, field: []const u8) usize {
    const f = n.childFromString(field) orelse return n.offset;
    return f.offset;
}
