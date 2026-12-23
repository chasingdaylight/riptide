//! A module's lines as stepping reads them: the line of an address in its
//! unit's line table and the address range it covers, and every range of
//! the same line of the same file. Ported from the RAD Debugger's
//! `dbg_engine/dbg_engine_user.c` (`d_lines_from_dbgi_key_path_voff`, of
//! whose lines stepping uses the first, the unit's;
//! `d_lines_array_from_dbgi_key_file_path_line_range` for one line) at
//! d33d0a49 (MIT; Epic Games Tools). The file is the line's own source
//! file, where the reference looks its path up again through the path
//! maps.
// cspell:ignore vaddr voff voffs dbgi
const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const rdi = rstd.rdi;

/// `Rng1U64`.
pub const Range = rstd.bytes.Range;

/// `D_Line`, for what stepping reads of it.
pub const Line = struct {
    file_idx: u32 = 0,
    line_num: u32 = 0,
    voff_range: Range = .{},
};

/// The line at `voff` in its unit's line table; null where none covers it.
pub fn lineFromVoff(p: *const rdi.Parsed, voff: u64) ?Line {
    const table = p.lineTable(p.lineTableFromUnit(p.unitFromVoff(voff)));
    const idx = rdi.lines.lineInfoIdxFromVoff(table, voff);
    if (idx >= table.count or idx + 1 >= table.voffs.len) return null;
    const l = table.lines.get(idx);
    return .{ .file_idx = l.file_idx, .line_num = l.line_num, .voff_range = .{ .min = table.voffs.get(idx), .max = table.voffs.get(idx + 1) } };
}

/// Every address range of line `line_num` of the source file `file_idx`
/// (or of the next line with code), from each of its addresses to the end
/// of its line in its unit's table, as virtual addresses from `base`.
pub fn rangesOfLine(arena: Allocator, p: *const rdi.Parsed, file_idx: u32, line_num: u32, base: u64) Allocator.Error![]const Range {
    if (file_idx == 0) return &.{};
    const file = p.element(.source_files, file_idx);
    const map = p.sourceLineMap(p.sourceLineMapFromSourceFile(file));
    const voffs = rdi.lines.lineVoffsFromNum(map, line_num);
    var out: std.ArrayList(Range) = .empty;
    for (0..@intCast(voffs.len)) |i| {
        const voff = voffs.get(i);
        const table = p.lineTable(p.lineTableFromUnit(p.unitFromVoff(voff)));
        const idx = rdi.lines.lineInfoIdxFromVoff(table, voff);
        if (idx >= table.count or idx + 1 >= table.voffs.len) continue;
        try out.append(arena, .{ .min = base + voff, .max = base + table.voffs.get(idx + 1) });
    }
    return out.items;
}

/// `r` moved up by `base`: `d_vaddr_range_from_voff_range`.
pub fn vaddrRange(r: Range, base: u64) Range {
    return .{ .min = r.min +% base, .max = r.max +% base };
}
