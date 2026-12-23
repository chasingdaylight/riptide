//! Tests: the debug info's tables (#258), Globals, Thread Locals, Types and
//! Procedures, as rows from the RDI of rstd's C test program (never run),
//! filtered as typed; and the Globals view's query row, opened by Search.
// cspell:ignore frompdb vaddr

const std = @import("std");
const bins = @import("rstd_test_bins");
const rstd = @import("rstd");
const eval = @import("../../../debug/eval/__root__.zig");
const frame_test = @import("../../_test/frame.zig");
const harness = @import("../../../ui/core/_test/harness.zig");
const info_tables = @import("../info_tables.zig");
const table = @import("../watch/table.zig");
const views = @import("../watch/views.zig");
const watch_rows = @import("../watch/text_rows.zig");

const testing = std.testing;
const module_base: u64 = 0x140000000;

/// A scope over the test program's RDI, its module loaded at `module_base`
/// and nothing stopped, with the tables' collections.
const Scope = struct {
    file: []u8,
    parsed: rstd.rdi.Parsed,
    c: eval.Ctx,
    arena: std.heap.ArenaAllocator,
    view: eval.viz.View,
    rules: eval.viz.core.ExpandRuleTable = .empty,

    fn init(s: *Scope) !void {
        const file = try rstd.rdi.frompdb.toFile(testing.allocator, .{
            .exe_name = "C:\\out\\prog.exe",
            .exe_data = bins.prog_c_image,
            .pdb_data = bins.prog_c_pdb,
            .deterministic = true,
            .thread_count = 2,
        });
        errdefer testing.allocator.free(file);
        s.* = .{ .file = file, .parsed = try rstd.rdi.parse(file), .c = .init(testing.allocator), .arena = .init(testing.allocator), .view = .init(testing.allocator) };
        const a = s.arena.allocator();
        const modules = [_]eval.scope.Module{.{ .vaddr_range = .{ .min = module_base, .max = module_base + 0x1000_0000 }, .name = "prog.exe", .rdi = &s.parsed }};
        const sc = try eval.scope.begin(&s.c, a, .{ .arch = .x64, .ip_vaddr = module_base, .modules = try a.dupe(eval.scope.Module, &modules), .reg_space = .{}, .process_space = .{}, .spaces = .{} }, .{});
        // zwanzig-disable-next-line optional-unwrap -- `scope.begin` always makes the macro map
        try info_tables.insert(&s.c, a, sc.ir.macro_map.?);
    }

    fn deinit(s: *Scope) void {
        s.view.deinit();
        s.c.deinit();
        s.arena.deinit();
        testing.allocator.free(s.file);
    }

    fn rows(s: *Scope, query: []const u8, typed: []const u8) ![]watch_rows.Row {
        return watch_rows.filtered(&s.c, s.arena.allocator(), &s.view, &s.rules, query, typed);
    }
};

fn hasName(rows: []const watch_rows.Row, name: []const u8) bool {
    return watch_rows.find(rows, name) != null;
}

test "ide debugger info tables: globals, thread locals, types and procedures, filtered" {
    var s: Scope = undefined;
    try s.init();
    defer s.deinit();

    const globals = try s.rows("query:globals", "");
    try testing.expect(hasName(globals, "prog_counter"));
    // as typed: only the names that hold every part, the closest first
    const some = try s.rows("query:globals", "prog_c");
    try testing.expect(some.len >= 1);
    try testing.expectEqualStrings("prog_counter", some[0].expr);
    for (some) |r| try testing.expect(std.mem.find(u8, r.expr, "prog") != null);
    try testing.expectEqual(@as(usize, 0), (try s.rows("query:globals", "no_such_name_here")).len);

    const tls = try s.rows("query:thread_locals", "prog");
    try testing.expect(hasName(tls, "prog_tls_value"));

    const types = try s.rows("query:types", "");
    try testing.expect(hasName(types, "point"));
    try testing.expect(hasName(types, "number"));

    // a procedure's name, and its address in the module
    const procs = try s.rows("query:procedures", "prog_add");
    const add = watch_rows.find(procs, "prog_add") orelse return error.TestUnexpectedResult;
    try testing.expect(std.mem.startsWith(u8, add.value, "0x14"));
    try testing.expect(!add.is_error);
}

test "ide debugger info tables: a name that is more than identifiers is evaluated in backticks" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try testing.expectEqualStrings("prog_counter", try info_tables.exprOf(a, "prog_counter"));
    try testing.expectEqualStrings("std.mem", try info_tables.exprOf(a, "std.mem"));
    try testing.expectEqualStrings("`a+b`", try info_tables.exprOf(a, "a+b"));
    try testing.expectEqualStrings("`f(int)`", try info_tables.exprOf(a, "f(int)"));
}

test "ide debugger info tables: Search opens the Globals view's query row, nothing stopped" {
    var f: frame_test.Fixture = undefined;
    try f.init();
    defer f.deinit();
    try f.frame.queue.push(views.globals_name, .{ .panel = f.frame.tree.focused.id });
    try f.step();
    try f.step();
    const root = f.h.state.rootBox() orelse return error.TestUnexpectedResult;
    try testing.expect(harness.findString(root, "Nothing is stopped.") != null);
    const tab = f.frame.tree.focused.selected_tab orelse return error.TestUnexpectedResult;
    try f.frame.queue.push("search", .{ .tab = tab.id });
    try f.step();
    const st = f.frame.panel_frame.states.find(table.TabState, tab.id) orelse return error.TestUnexpectedResult;
    try testing.expect(st.filter.query.open);
    try testing.expectEqualStrings("", st.filter.text());
}
