const std = @import("std");

const keys = @import("../../form/keys.zig");
const literal = @import("../literal.zig");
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

test "the standard files' keys are RIPTIDE's, in the same order, with the same names" {
    const zig = standard.files(.zig)[0].text;
    const header = standard.files(.c)[0].text;
    const source = standard.files(.c)[1].text;
    var zig_tags = std.mem.tokenizeAny(u8, try between(zig, "pub const Key = enum {", "}"), " \r\n,");
    var c_tags = std.mem.tokenizeAny(u8, try between(header, "typedef enum RiptideKey {", "RIPTIDE_KEY_COUNT"), " \r\n,");
    var zig_names: Strings = .{ .text = try between(zig, "u8 } = .{", "};"), .quote = ", \"" };
    var c_names: Strings = .{ .text = try between(source, "riptide_keys[] = {", "};"), .quote = "L\"" };
    for (std.enums.values(keys.Key), keys.names) |key, name| {
        try std.testing.expectEqualStrings(@tagName(key), zig_tags.next() orelse "");
        var buf: [32]u8 = undefined;
        var w: std.Io.Writer = .fixed(&buf);
        try literal.key(&w, .c, key);
        try std.testing.expectEqualStrings(w.buffered(), c_tags.next() orelse "");
        if (key == .none) continue;
        try std.testing.expectEqualStrings(name, zig_names.next() orelse "");
        try std.testing.expectEqualStrings(name, c_names.next() orelse "");
    }
    try std.testing.expectEqual(null, zig_names.next());
    try std.testing.expectEqual(null, c_names.next());
    try std.testing.expectEqual(null, zig_tags.next());
    try std.testing.expectEqual(null, c_tags.next());
}

// the strings of `text` that begin with `quote`
const Strings = struct {
    text: []const u8,
    quote: []const u8,
    at: usize = 0,

    fn next(self: *Strings) ?[]const u8 {
        const start = (std.mem.findPos(u8, self.text, self.at, self.quote) orelse return null) + self.quote.len;
        const end = std.mem.findScalarPos(u8, self.text, start, '"') orelse return null;
        self.at = end + 1;
        return self.text[start..end];
    }
};

// the text of `text` after `start` and before the next `end`
fn between(text: []const u8, start: []const u8, end: []const u8) error{TestExpectedText}![]const u8 {
    const from = (std.mem.find(u8, text, start) orelse return error.TestExpectedText) + start.len;
    const to = std.mem.findPos(u8, text, from, end) orelse return error.TestExpectedText;
    return text[from..to];
}
