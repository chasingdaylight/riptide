//! The disassembler on rstd's C test program, compiled for x86_64-windows
//! and never run: the control-flow points of `main`, and its text with
//! symbols and source lines from its debug info.
// cspell:ignore vaddr voff frompdb

const std = @import("std");
const rstd = @import("rstd");
const bins = @import("rstd_test_bins");
const disasm = @import("../__root__.zig");

const testing = std.testing;
const rdi = rstd.rdi;

const module_base: u64 = 0x1_4000_0000;

const Program = struct {
    file: []u8,
    parsed: rdi.Parsed,
    pe: rstd.pe.BinInfo,

    fn init(p: *Program) !void {
        p.file = try rdi.frompdb.toFile(testing.allocator, .{
            .exe_name = "C:\\out\\prog.exe",
            .exe_data = bins.prog_c_image,
            .pdb_data = bins.prog_c_pdb,
            .deterministic = true,
            .thread_count = 2,
        });
        errdefer testing.allocator.free(p.file);
        p.parsed = try rdi.parse(p.file);
        p.pe = try .init(testing.allocator, bins.prog_c_image);
    }

    fn deinit(p: *Program) void {
        p.pe.deinit(testing.allocator);
        testing.allocator.free(p.file);
    }

    /// The code of the procedure `name`, from the image, and its address.
    fn code(p: *Program, name: []const u8) !struct { bytes: []const u8, vaddr: u64 } {
        const proc = p.parsed.procedureFromName(name);
        const first = p.parsed.firstVoffFromProcedure(proc);
        const opl = p.parsed.oplVoffFromProcedure(proc);
        if (first == 0 or opl <= first) return error.NoProcedure;
        const foff = p.pe.foffFromVoff(first);
        return .{ .bytes = bins.prog_c_image[@intCast(foff)..][0..@intCast(opl - first)], .vaddr = module_base + first };
    }

    fn vaddrOf(p: *Program, name: []const u8) u64 {
        return module_base + p.parsed.firstVoffFromProcedure(p.parsed.procedureFromName(name));
    }
};

test "control flow: main's calls go to the procedures it calls, and it returns" {
    var p: Program = undefined;
    try p.init();
    defer p.deinit();
    const main = try p.code("main");
    const mask: disasm.InstFlags = .{ .call = true, .@"return" = true };
    const info = try disasm.ctrl_flow.fromCode(testing.allocator, mask, false, .x64, main.vaddr, main.bytes);
    defer testing.allocator.free(info.exit_points);
    try testing.expectEqual(@as(u64, main.bytes.len), info.total_size);
    var called_add = false;
    var called_scale = false;
    var returns: usize = 0;
    for (info.exit_points) |pt| {
        try testing.expect(pt.vaddr >= main.vaddr and pt.vaddr < main.vaddr + main.bytes.len);
        if (pt.inst_flags.call and pt.jump_dest_vaddr == p.vaddrOf("prog_add")) called_add = true;
        if (pt.inst_flags.call and pt.jump_dest_vaddr == p.vaddrOf("prog_scale")) called_scale = true;
        if (pt.inst_flags.@"return") returns += 1;
    }
    try testing.expect(called_add and called_scale);
    try testing.expectEqual(@as(usize, 1), returns);
}

/// Lines of `prog.c` for the text's source lines, whatever the path the
/// debug info names.
fn progLine(ctx: ?*anyopaque, a: std.mem.Allocator, path: []const u8, num: u32) std.mem.Allocator.Error!disasm.text.SourceLine {
    _ = ctx;
    if (!std.ascii.endsWithIgnoreCase(path, "prog.c")) return .missing;
    const src = std.Io.Dir.cwd().readFileAlloc(testing.io, "vendor/rstd/test/bins/prog.c", a, .limited(1 << 20)) catch return .missing;
    var it = std.mem.splitScalar(u8, src, '\n');
    var n: u32 = 1;
    while (it.next()) |line| : (n += 1) {
        if (n == num) return .{ .text = line };
    }
    return .missing;
}

fn pendingLine(ctx: ?*anyopaque, a: std.mem.Allocator, path: []const u8, num: u32) std.mem.Allocator.Error!disasm.text.SourceLine {
    _ = .{ ctx, a, path, num };
    return .pending;
}

test "text: main with its source file, its lines and the symbols it calls" {
    var p: Program = undefined;
    try p.init();
    defer p.deinit();
    const main = try p.code("main");
    const params: disasm.text.Params = .{
        .vaddr = main.vaddr,
        .style_flags = .{ .addresses = true, .source_files_names = true, .source_lines = true, .symbol_names = true },
        .base_vaddr = module_base,
        .rdi = &p.parsed,
    };
    var cache: disasm.Cache = .init(testing.allocator);
    defer cache.deinit();
    const info = try cache.get(main.bytes, params, .{ .line = progLine });
    try testing.expect(!info.stale);

    // the file first, then the line of the call, then the call to prog_add
    try testing.expect(info.lines[0].flags.decorative);
    try testing.expect(std.mem.startsWith(u8, info.lineText(0), "> "));
    try testing.expect(std.ascii.endsWithIgnoreCase(info.lineText(0), "prog.c"));
    var add_line: ?usize = null;
    var call_line: ?usize = null;
    for (0..info.lines.len) |i| {
        const t = info.lineText(i);
        if (std.mem.find(u8, t, "// mark: main_add") != null) add_line = i;
        if (std.mem.endsWith(u8, t, "(prog_add)")) call_line = i;
    }
    const a = add_line orelse return error.NoSourceLine;
    const c = call_line orelse return error.NoCall;
    try testing.expect(info.lines[a].flags.decorative and a < c);
    try testing.expect(!info.lines[c].flags.decorative);
    try testing.expectEqual(p.vaddrOf("prog_add"), info.lines[c].addr);
    // an instruction's line has its address, indented where there is debug info
    var buf: [32]u8 = undefined;
    try testing.expect(std.mem.startsWith(u8, info.lineText(c), try std.mem.print(&buf, "  0x{x:0>16}", .{main.vaddr + info.lines[c].code_off})));
    // the line of a code offset is its instruction's, not a decoration's
    try testing.expectEqual(c, info.idxFromCodeOff(info.lines[c].code_off));

    // the same code and parameters are the same disassembly
    try testing.expect(info == try cache.get(main.bytes, params, .{ .line = progLine }));
    cache.endFrame();
}

test "text: a source line not loaded yet makes the disassembly stale" {
    var p: Program = undefined;
    try p.init();
    defer p.deinit();
    const main = try p.code("main");
    var cache: disasm.Cache = .init(testing.allocator);
    defer cache.deinit();
    cache.evict_after = 0;
    const params: disasm.text.Params = .{ .vaddr = main.vaddr, .style_flags = .{ .source_lines = true }, .base_vaddr = module_base, .rdi = &p.parsed };
    const stale = try cache.get(main.bytes, params, .{ .line = pendingLine });
    try testing.expect(stale.stale);
    const fresh = try cache.get(main.bytes, params, .{ .line = progLine });
    try testing.expect(!fresh.stale);
    cache.endFrame();
    cache.endFrame();
    try testing.expectEqual(@as(u32, 0), cache.entries.count());
}
