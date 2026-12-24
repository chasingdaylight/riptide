//! Values that are not in one place: a record of rstd's optimized DWARF
//! program in two registers.

const std = @import("std");
const rstd = @import("rstd");
const bins = @import("rstd_test_bins");
const Fixture = @import("fixture.zig").Fixture;
const Process = @import("process.zig").Process;
const s = @import("stopped.zig");

const testing = std.testing;
const rdi = rstd.rdi;

/// The number of the line of the program marked `mark: name`.
fn markLine(name: []const u8) !u32 {
    var it = std.mem.splitScalar(u8, bins.dwarf5_opt_c_src, '\n');
    var n: u32 = 1;
    while (it.next()) |line| : (n += 1) {
        const at = std.mem.find(u8, line, "mark: ") orelse continue;
        if (std.mem.eql(u8, std.mem.trimEnd(u8, line[at + 6 ..], " \r"), name)) return n;
    }
    return error.NoSuchMark;
}

fn sourceFile(p: *const rdi.Parsed, name: []const u8) !rdi.format.SourceFile {
    const files = p.table(.source_files);
    for (0..@intCast(files.len)) |i| {
        const node = p.element(.file_path_nodes, files.get(i).file_path_node_idx);
        if (std.mem.eql(u8, p.stringFromIdx(node.name_string_idx), name)) return files.get(i);
    }
    return error.NoSourceFile;
}

/// The local `name` of the procedure's outermost scope.
fn local(p: *const rdi.Parsed, procedure: []const u8, name: []const u8) !rdi.format.Symbol {
    const scope = p.element(.scopes, rdi.lookup.procedureFromName(p, procedure).root_scope_idx);
    const locals = p.table(.local_variables).sub(scope.local_first, scope.local_count);
    for (0..@intCast(locals.len)) |i| {
        if (std.mem.eql(u8, p.stringFromIdx(locals.get(i).name_string_idx), name)) return locals.get(i);
    }
    return error.NoLocal;
}

test "C, optimized: a record in two registers" {
    var f: Fixture = undefined;
    try f.initDwarf(bins.dwarf5_opt_c_image, s.module_base);
    defer f.deinit();
    const p = &f.parsed;
    // in the loop's end: after it only a part is left
    const voff = rdi.lookup.firstVoffFromSourceFileLineNum(p, try sourceFile(p, "dwarf.c"), try markLine("split_done")) - 1;
    // which registers is the compiler's to say
    const loc = p.locationFromLocationVoff((try local(p, "dw_split", "s")).location, voff);
    const code = p.table(.locations_bytecode_data).data[@intCast(rdi.location.bytecodeDataOff(loc))..];
    const piece = 1 + rdi.eval.EvalOp.reg_read.info().decodes + 1 + rdi.eval.EvalOp.partial_value.info().decodes;
    const first: rdi.regs.RegCodeX64 = @fromBackingInt(code[1]);
    const count: rdi.regs.RegCodeX64 = @fromBackingInt(code[1 + piece]);
    try testing.expect(first != count);

    var proc: Process = .{};
    proc.setReg(first.name(), 0x1_0000_0002);
    // the rest of the register is not the member's
    proc.setReg(count.name(), 0xffff_ffff_0000_0007);
    try s.stop(&f, &proc, s.module_base + voff);
    try s.expectUint(&f, "s.first", 0x1_0000_0002);
    try s.expectInt(&f, "s.count", 7);
    try s.expectInt(&f, "s.count + s.first", 9);
    try s.expectType(&f, "s", "span");
}
