const std = @import("std");

const standard = @import("../standard.zig");
const syntax = @import("../syntax.zig");

test "the standard files are embedded" {
    const zig = standard.files(.zig);
    try std.testing.expectEqualStrings("riptide_form.zig", zig[0].name);
    const tree = try syntax.parse(.zig, zig[0].text);
    defer syntax.ts.ts_tree_delete(tree);
    try std.testing.expect(!syntax.ts.ts_node_has_error(syntax.ts.ts_tree_root_node(tree)));
    // tree-sitter does not preprocess, so C's macros (CALLBACK) are not read cleanly
    const c = standard.files(.c);
    try std.testing.expectEqualStrings("riptide_form.h", c[0].name);
    try std.testing.expect(std.mem.find(u8, c[0].text, "BOOL riptide_create(") != null);
    try std.testing.expect(std.mem.find(u8, c[1].text, "#include \"riptide_form.h\"") != null);
}

test "the list of riptide_form.h's names is what it declares" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const header = standard.files(.c)[0].text;
    const tree = try syntax.parse(.c, header);
    defer syntax.ts.ts_tree_delete(tree);
    var found: std.ArrayList([]const u8) = .empty;
    try declared(arena.allocator(), header, syntax.ts.ts_tree_root_node(tree), &found);
    for (found.items) |name| {
        if (!has(&standard.c_names, name)) {
            std.log.err("riptide_form.h declares {s}, which standard.c_names leaves out", .{name});
            return error.TestUnexpectedResult;
        }
    }
    for (standard.c_names) |name| {
        if (!has(found.items, name)) {
            std.log.err("standard.c_names has {s}, which riptide_form.h does not declare", .{name});
            return error.TestUnexpectedResult;
        }
    }
}

fn has(names: []const []const u8, name: []const u8) bool {
    for (names) |n| if (std.mem.eql(u8, n, name)) return true;
    return false;
}

/// The ordinary names the header declares under `node`: macros, enumerators,
/// typedefs, functions and variables (not tags, fields or parameters)
fn declared(arena: std.mem.Allocator, header: []const u8, node: syntax.ts.TSNode, out: *std.ArrayList([]const u8)) !void {
    if (syntax.is(node, "preproc_def") or syntax.is(node, "preproc_function_def") or syntax.is(node, "enumerator")) {
        if (syntax.field(node, "name")) |name| try out.append(arena, syntax.text(header, name));
    }
    if (syntax.is(node, "type_definition") or syntax.is(node, "declaration")) {
        var d = syntax.field(node, "declarator");
        while (d) |at| {
            const inner = syntax.field(at, "declarator") orelse at;
            if (syntax.is(inner, "parenthesized_declarator")) {
                d = syntax.ts.ts_node_named_child(inner, 0);
            } else if (syntax.ts.ts_node_eq(inner, at)) {
                try out.append(arena, syntax.text(header, at));
                d = null;
            } else d = inner;
        }
    }
    for (try syntax.children(arena, node)) |child| try declared(arena, header, child, out);
}
