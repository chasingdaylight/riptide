const std = @import("std");

const syntax = @import("../syntax.zig");

const ts = syntax.ts;

/// How many nodes of type `name` the tree under `node` has
fn count(node: ts.TSNode, name: []const u8) usize {
    var n: usize = @intFromBool(syntax.is(node, name));
    for (0..ts.ts_node_child_count(node)) |i| n += count(ts.ts_node_child(node, @intCast(i)), name);
    return n;
}

/// The first node of type `name` under `node`, depth first
fn first(node: ts.TSNode, name: []const u8) ?ts.TSNode {
    if (syntax.is(node, name)) return node;
    for (0..ts.ts_node_child_count(node)) |i| {
        if (first(ts.ts_node_child(node, @intCast(i)), name)) |found| return found;
    }
    return null;
}

test "tree-sitter parses a table in C" {
    const source =
        \\enum { A_X, A_COUNT };
        \\const RiptideControl a_controls[A_COUNT] = {
        \\    // a comment
        \\    [A_X] = { .kind = RIPTIDE_LABEL, .text = L"x", .x = -4 },
        \\};
    ;
    const tree = try syntax.parse(.c, source);
    defer ts.ts_tree_delete(tree);
    const root = ts.ts_tree_root_node(tree);
    try std.testing.expect(!ts.ts_node_has_error(root));
    try std.testing.expectEqual(2, count(root, "enumerator"));
    try std.testing.expectEqual(1, count(root, "comment"));
    try std.testing.expectEqual(4, count(root, "initializer_pair"));
    const string = first(root, "string_literal") orelse return error.TestExpectedEqual;
    try std.testing.expectEqualStrings("L\"x\"", syntax.text(source, string));
    try std.testing.expectEqual(4, syntax.line(string));
}

test "tree-sitter parses a table in Zig" {
    const source =
        \\pub const Control = enum { x };
        \\pub const form: riptide_form.Form = .{
        \\    .controls = &.{
        \\        // a comment
        \\        .{ .kind = .label, .text = "x", .x = -4, .click = handlers.x_click },
        \\    },
        \\};
    ;
    const tree = try syntax.parse(.zig, source);
    defer ts.ts_tree_delete(tree);
    const root = ts.ts_tree_root_node(tree);
    try std.testing.expect(!ts.ts_node_has_error(root));
    try std.testing.expectEqual(2, ts.ts_node_named_child_count(root));
    try std.testing.expectEqual(1, count(root, "container_field"));
    try std.testing.expectEqual(1, count(root, "comment"));
    try std.testing.expectEqual(5, count(root, "assignment_expression"));
    const string = first(root, "string") orelse return error.TestExpectedEqual;
    try std.testing.expectEqualStrings("\"x\"", syntax.text(source, string));
    try std.testing.expectEqual(5, syntax.line(string));
}

test "a syntax error shows in the tree" {
    const tree = try syntax.parse(.zig, "pub const form = .{ .x = };");
    defer ts.ts_tree_delete(tree);
    try std.testing.expect(ts.ts_node_has_error(ts.ts_tree_root_node(tree)));
}
