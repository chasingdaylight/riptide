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

/// The child of `node` in the grammar's field `name`, if it has one
pub fn field(node: ts.TSNode, name: []const u8) ?ts.TSNode {
    const found = ts.ts_node_child_by_field_name(node, name.ptr, @intCast(name.len));
    return if (ts.ts_node_is_null(found)) null else found;
}

/// The children of `node`, named or not, in order
pub fn children(arena: std.mem.Allocator, node: ts.TSNode) error{OutOfMemory}![]ts.TSNode {
    const all = try arena.alloc(ts.TSNode, ts.ts_node_child_count(node));
    for (all, 0..) |*child, i| child.* = ts.ts_node_child(node, @intCast(i));
    return all;
}

/// The first node under `node`, depth first, that is a syntax error or a
/// missing token, or holds one tree-sitter does not show
pub fn firstError(node: ts.TSNode) ?ts.TSNode {
    if (isEmptyField(node)) return null;
    if (ts.ts_node_is_error(node) or ts.ts_node_is_missing(node)) return node;
    if (!ts.ts_node_has_error(node)) return null;
    var shown = false;
    for (0..ts.ts_node_child_count(node)) |i| {
        const child = ts.ts_node_child(node, @intCast(i));
        if (firstError(child)) |found| return found;
        shown = shown or ts.ts_node_has_error(child);
    }
    // the error is in a hidden child, unless it was an empty field's
    return if (shown) null else node;
}

/// Whether `node` is what tree-sitter-zig (v1.1.2) reads in the braces of
/// an empty container, `enum {}`: a field whose name is missing
pub fn isEmptyField(node: ts.TSNode) bool {
    if (!is(node, "container_field") or ts.ts_node_named_child_count(node) != 1) return false;
    const name = field(node, "name") orelse return false;
    return ts.ts_node_start_byte(name) == ts.ts_node_end_byte(name);
}

/// The first named child of `node` of the grammar's type `name`
pub fn childOf(node: ts.TSNode, name: []const u8) ?ts.TSNode {
    for (0..ts.ts_node_named_child_count(node)) |i| {
        const c = ts.ts_node_named_child(node, @intCast(i));
        if (is(c, name)) return c;
    }
    return null;
}
