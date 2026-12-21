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
