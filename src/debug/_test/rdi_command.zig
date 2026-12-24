const std = @import("std");
const bins = @import("rstd_test_bins");

const rdi_command = @import("../rdi_command.zig");

const testing = std.testing;
const Allocator = std.mem.Allocator;

/// Runs `riptide rdi` with `args`; returns its exit code and what it said.
fn rdiWith(a: Allocator, args: []const []const u8) !struct { code: u8, text: []const u8 } {
    var out: std.Io.Writer.Allocating = .init(a);
    const code = try rdi_command.run(testing.allocator, testing.io, args, &out.writer);
    return .{ .code = code, .text = out.written() };
}

/// The line of `src` that carries `// mark: name`.
fn markLine(src: []const u8, name: []const u8) !u32 {
    var line: u32 = 1;
    var it = std.mem.splitScalar(u8, src, '\n');
    while (it.next()) |l| : (line += 1) {
        const at = std.mem.find(u8, l, "// mark: ") orelse continue;
        // A checkout may give the submodule's sources CRLF line ends.
        const rest = std.mem.trimEnd(u8, l[at + 9 ..], " \r");
        if (std.mem.eql(u8, rest, name)) return line;
    }
    return error.NoMark;
}

/// Whether the dump has a line table entry at `line`.
fn hasLine(a: Allocator, dump: []const u8, line: u32) !bool {
    const needle = try a.print("line: {d}", .{line});
    var from: usize = 0;
    while (std.mem.findPos(u8, dump, from, needle)) |at| {
        const end = at + needle.len;
        if (end == dump.len or !std.ascii.isDigit(dump[end])) return true;
        from = end;
    }
    return false;
}

/// `data`, a PDB or an image, written to a new folder, converted, and the
/// result dumped.
fn convertAndDump(a: Allocator, dir: []const u8, tmp: std.Io.Dir, data: []const u8) ![]const u8 {
    try tmp.writeFile(testing.io, .{ .sub_path = "prog", .data = data });
    const path = try a.print("{s}/prog", .{dir});
    const rdi_path = try a.print("{s}/prog.rdi", .{dir});
    const out_arg = try a.print("--out:{s}", .{rdi_path});
    const converted = try rdiWith(a, &.{ out_arg, "--threads:2", path });
    try testing.expectEqualStrings("", converted.text);
    try testing.expectEqual(0, converted.code);
    const dumped = try rdiWith(a, &.{ "--dump", rdi_path });
    try testing.expectEqual(0, dumped.code);
    return dumped.text;
}

test "rdi converts the C program's PDB, and its dump has the procedures, locals and lines" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dir = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const dump = try convertAndDump(a, dir, tmp.dir, bins.prog_c_pdb);
    for ([_][]const u8{ "'prog_add': // procedures[", "'prog_scale': // procedures[", "'main': // procedures[" }) |proc| {
        try testing.expect(std.mem.find(u8, dump, proc) != null);
    }
    for ([_][]const u8{ "'a': {type_idx", "'b': {type_idx", "'sum': {type_idx", "'argc': {type_idx" }) |local| {
        try testing.expect(std.mem.find(u8, dump, local) != null);
    }
    try testing.expect(std.mem.find(u8, dump, "'prog_counter': // global_variables[") != null);
    try testing.expect(std.mem.find(u8, dump, "prog.c") != null);
    for ([_][]const u8{ "add_sum", "add_return", "scale_body", "main_point", "main_add", "main_return" }) |mark| {
        try testing.expect(try hasLine(a, dump, try markLine(bins.prog_c_src, mark)));
    }
}

test "rdi converts the Zig program's PDB, and its dump has the procedures, locals and lines" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dir = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const dump = try convertAndDump(a, dir, tmp.dir, bins.prog_zig_pdb);
    for ([_][]const u8{ "add': // procedures[", "sliceLen': // procedures[", "main': // procedures[" }) |proc| {
        try testing.expect(std.mem.find(u8, dump, proc) != null);
    }
    for ([_][]const u8{ "'sum': {type_idx", "'s': {type_idx", "'opt': {type_idx", "'extra': {type_idx" }) |local| {
        try testing.expect(std.mem.find(u8, dump, local) != null);
    }
    try testing.expect(std.mem.find(u8, dump, "prog.zig") != null);
    for ([_][]const u8{ "add_sum", "slice_len_body", "main_point", "main_add", "main_counter" }) |mark| {
        try testing.expect(try hasLine(a, dump, try markLine(bins.prog_zig_src, mark)));
    }
}

test "rdi converts an image's DWARF, and says when it has none" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dir = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    for ([_][]const u8{ bins.dwarf4_c_image, bins.dwarf5_c_image }) |image| {
        const dump = try convertAndDump(a, dir, tmp.dir, image);
        for ([_][]const u8{ "'dw_add': // procedures[", "'main': // procedures[", "'a': {type_idx", "'sum': {type_idx", "'dw_counter': // global_variables[", "dwarf.c" }) |text| {
            try testing.expect(std.mem.find(u8, dump, text) != null);
        }
        for ([_][]const u8{ "add_sum", "add_return", "scale_body", "main_return" }) |mark| {
            try testing.expect(try hasLine(a, dump, try markLine(bins.dwarf5_c_src, mark)));
        }
    }

    try tmp.dir.writeFile(testing.io, .{ .sub_path = "none.exe", .data = bins.prog_c_image });
    const none = try rdiWith(a, &.{ try a.print("--out:{s}/x.rdi", .{dir}), try a.print("{s}/none.exe", .{dir}) });
    try testing.expectEqual(1, none.code);
    try testing.expect(std.mem.find(u8, none.text, "does not convert: NoDebugInfo") != null);
}

test "rdi says what is wrong with a missing or damaged PDB and a bad command line" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const dir = try a.print(".zig-cache/tmp/{s}", .{tmp.sub_path});
    const out_arg = try a.print("--out:{s}/x.rdi", .{dir});

    const missing = try rdiWith(a, &.{ out_arg, try a.print("{s}/none.pdb", .{dir}) });
    try testing.expectEqual(1, missing.code);
    try testing.expect(std.mem.find(u8, missing.text, "cannot read the file") != null);

    const pdb = bins.prog_c_pdb;
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "cut.pdb", .data = pdb[0 .. pdb.len / 8] });
    const cut = try rdiWith(a, &.{ out_arg, try a.print("{s}/cut.pdb", .{dir}) });
    try testing.expectEqual(1, cut.code);
    try testing.expect(std.mem.find(u8, cut.text, "does not convert") != null);

    try tmp.dir.writeFile(testing.io, .{ .sub_path = "junk.rdi", .data = "not an RDI file" });
    const junk = try rdiWith(a, &.{ "--dump", try a.print("{s}/junk.rdi", .{dir}) });
    try testing.expectEqual(1, junk.code);

    try testing.expectEqual(2, (try rdiWith(a, &.{"x.pdb"})).code);
    try testing.expectEqual(2, (try rdiWith(a, &.{ out_arg, "--threads:0", "x.pdb" })).code);
    try testing.expectEqual(2, (try rdiWith(a, &.{out_arg})).code);
}
