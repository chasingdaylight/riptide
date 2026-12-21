//! A form's file as tree-sitter parses it: the languages and their grammars

const std = @import("std");

pub const ts = @import("tree_sitter");

/// A language RIPTIDE writes forms in
pub const Language = enum { c, zig };

pub const ParseError = error{ParseFailed};

/// The syntax tree of `source` in `language`; the caller deletes it with `ts.ts_tree_delete`
pub fn parse(language: Language, source: []const u8) ParseError!*ts.TSTree {
    const parser = ts.ts_parser_new() orelse return error.ParseFailed;
    defer ts.ts_parser_delete(parser);
    const grammar = switch (language) {
        .c => ts.tree_sitter_c(),
        .zig => ts.tree_sitter_zig(),
    };
    if (!ts.ts_parser_set_language(parser, grammar)) return error.ParseFailed;
    const len = std.math.cast(u32, source.len) orelse return error.ParseFailed;
    return ts.ts_parser_parse_string(parser, null, source.ptr, len) orelse error.ParseFailed;
}

/// The text of `node` in `text`, the source it was parsed from
pub fn text(source: []const u8, node: ts.TSNode) []const u8 {
    return source[ts.ts_node_start_byte(node)..ts.ts_node_end_byte(node)];
}

/// Whether `node` is of the grammar's type `name`
pub fn is(node: ts.TSNode, name: []const u8) bool {
    return std.mem.eql(u8, std.mem.span(ts.ts_node_type(node)), name);
}

/// The line of `node`, counted from 1
pub fn line(node: ts.TSNode) u32 {
    return ts.ts_node_start_point(node).row + 1;
}
