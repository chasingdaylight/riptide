//! Tests: where a name is typed in an expression, and the names given.

const std = @import("std");
const bins = @import("rstd_test_bins");
const eval = @import("../__root__.zig");
const Fixture = @import("fixture.zig").Fixture;
const Process = @import("process.zig").Process;
const s = @import("stopped.zig");

const testing = std.testing;
const complete = eval.complete;

test "complete: the name typed, and what it is a member of" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Case = struct { text: []const u8, name: []const u8, base: []const u8 = "" };
    for ([_]Case{
        .{ .text = "cou", .name = "cou" },
        .{ .text = "1 + cou", .name = "cou" },
        .{ .text = "p->", .name = "", .base = "p" },
        .{ .text = "*p->wei", .name = "wei", .base = "p" },
        .{ .text = "a + b.c [ 2 ] . d", .name = "d", .base = "b.c [ 2 ]" },
        .{ .text = "(*p).x", .name = "x", .base = "(*p)" },
        .{ .text = "f(a, g(b)[1]).y", .name = "y", .base = "f(a, g(b)[1])" },
        .{ .text = "x[(a.b", .name = "b", .base = "a" },
        .{ .text = "`list<int>`.si", .name = "si", .base = "`list<int>`" },
        .{ .text = "std::vec", .name = "std::vec" },
        .{ .text = "$exc", .name = "$exc" },
        .{ .text = "", .name = "" },
    }) |c| {
        const p = try complete.placeAt(a, c.text, c.text.len) orelse return error.TestUnexpectedResult;
        try testing.expectEqualStrings(c.name, c.text[p.start..p.end]);
        try testing.expectEqualStrings(c.base, p.base);
    }
    for ([_][]const u8{ "12", "0x1f", "1.", "\"a b", "'x", "+.x", ")", "`list", "`a b` + `list" }) |text| {
        const p = try complete.placeAt(a, text, text.len) orelse continue;
        if (p.end != p.start) return error.TestUnexpectedResult;
    }
    // the cursor in the middle
    const p = try complete.placeAt(a, "count + 1", 3) orelse return error.TestUnexpectedResult;
    try testing.expectEqual(3, p.end);
}

fn expectFirst(f: *Fixture, text: []const u8, want: []const u8, kind: complete.Kind, type_name: []const u8) !void {
    const place = try complete.placeAt(f.a(), text, text.len) orelse return error.TestUnexpectedResult;
    const got = try complete.names(&f.c, f.a(), text, place);
    if (got.items.len == 0) return error.TestNoNames;
    try testing.expectEqualStrings(want, got.items[0].name);
    try testing.expectEqual(kind, got.items[0].kind);
    try testing.expectEqualStrings(type_name, got.items[0].type);
}

test "complete: locals, members, then the program's names" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, s.module_base);
    defer f.deinit();
    var p: Process = .{};
    try s.stopInScale(&f, &p, .{});
    try expectFirst(&f, "p", "p", .local, "point *");
    try expectFirst(&f, "p->", "x", .member, "int32");
    try expectFirst(&f, "p.wei", "weight", .member, "double");
    try expectFirst(&f, "(*p).y", "y", .member, "int32");
    try expectFirst(&f, "k * prog_cou", "prog_counter", .global, "");
    try expectFirst(&f, "prog_sc", "prog_scale", .function, "");
    try expectFirst(&f, "poin", "point", .type, "");
    // a letter alone is not looked for in the whole program
    const place = try complete.placeAt(f.a(), "k", 1) orelse return error.TestUnexpectedResult;
    const got = try complete.names(&f.c, f.a(), "k", place);
    try testing.expectEqual(1, got.items.len);
}
