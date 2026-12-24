//! The languages the editor knows by their files' names, their grammars,
//! and their queries, compiled once when first asked for.

const std = @import("std");
const ts = @import("tree_sitter");
const sources = @import("tree_sitter_queries");
const Query = @import("Query.zig");

const Allocator = std.mem.Allocator;

pub const Language = enum {
    c,
    zig,
    /// Its blocks; what their text has is `markdown_inline`'s, a layer.
    markdown,
    markdown_inline,

    /// The language of a file named `path`; null for one not known.
    pub fn fromPath(path: []const u8) ?Language {
        const ext = std.Io.Dir.path.extension(path);
        const exts = [_]struct { []const u8, Language }{ .{ ".c", .c }, .{ ".h", .c }, .{ ".zig", .zig }, .{ ".zon", .zig }, .{ ".md", .markdown }, .{ ".markdown", .markdown } };
        for (exts) |e| if (std.ascii.eqlIgnoreCase(ext, e[0])) return e[1];
        return null;
    }

    /// The language a Markdown fence or an injections query calls `name`:
    /// as its files' extension does, or `markdown_inline`.
    pub fn fromName(name: []const u8) ?Language {
        if (std.mem.eql(u8, name, @tagName(Language.markdown_inline))) return .markdown_inline;
        var buf: [32]u8 = undefined;
        return fromPath(std.fmt.bufPrint(&buf, "x.{s}", .{name}) catch return null);
    }

    /// Whether its text is prose, but for the code in it.
    pub fn isProse(self: Language) bool {
        return switch (self) {
            .c, .zig => false,
            .markdown, .markdown_inline => true,
        };
    }

    pub fn grammar(self: Language) ?*const ts.TSLanguage {
        return switch (self) {
            .c => ts.tree_sitter_c(),
            .zig => ts.tree_sitter_zig(),
            .markdown => ts.tree_sitter_markdown(),
            .markdown_inline => ts.tree_sitter_markdown_inline(),
        };
    }
};

pub const Kind = enum { highlights, folds, indents, injections };

/// A query's text; empty where there is none (tree-sitter-c has no
/// indents; its folds query and Markdown's folds and injections are
/// RIPTIDE's own).
fn source(lang: Language, kind: Kind) []const u8 {
    return switch (lang) {
        .c => switch (kind) {
            .highlights => sources.tree_sitter_c_highlights,
            .folds => sources.tree_sitter_c_folds,
            .indents, .injections => "",
        },
        .zig => switch (kind) {
            .highlights => sources.tree_sitter_zig_highlights,
            .folds => sources.tree_sitter_zig_folds,
            .indents => sources.tree_sitter_zig_indents,
            .injections => "",
        },
        .markdown => switch (kind) {
            .highlights => sources.tree_sitter_markdown_highlights,
            .folds => sources.tree_sitter_markdown_folds,
            .indents => "",
            .injections => sources.tree_sitter_markdown_injections,
        },
        .markdown_inline => if (kind == .highlights) sources.tree_sitter_markdown_inline_highlights else "",
    };
}

const count = @typeInfo(Language).@"enum".field_names.len * @typeInfo(Kind).@"enum".field_names.len;

/// The queries compiled so far.
pub const Queries = struct {
    gpa: Allocator,
    compiled: [count]?Query = @splat(null),
    /// Those that would not compile, so as not to try again.
    failed: [count]bool = @splat(false),

    pub fn init(gpa: Allocator) Queries {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Queries) void {
        for (&self.compiled) |*q| if (q.*) |*c| c.deinit();
    }

    /// The query `kind` of `lang`; null where there is none, or where it
    /// does not compile with the grammar.
    pub fn get(self: *Queries, lang: Language, kind: Kind) Allocator.Error!?*const Query {
        const i = @as(usize, @backingInt(lang)) * @typeInfo(Kind).@"enum".field_names.len + @backingInt(kind);
        if (self.compiled[i]) |*q| return q;
        const text = source(lang, kind);
        if (self.failed[i] or text.len == 0) return null;
        self.compiled[i] = Query.init(self.gpa, lang.grammar(), text) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.BadQuery => {
                self.failed[i] = true;
                return null;
            },
        };
        if (self.compiled[i]) |*q| return q;
        return null;
    }
};
