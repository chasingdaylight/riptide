//! The text of a range of code disassembled: a line for each instruction
//! (its address, its bytes, its text and the symbol it jumps to, as the
//! style asks) and, before it where the debug info says so, its source
//! file's name and its source line, as decorative lines. Ported from the
//! RAD Debugger's `disasm/disasm.h` (`DASM_Params`, `DASM_Line`,
//! `DASM_StyleFlags`) and `disasm/disasm.c` (the body of
//! `dasm_artifact_create`, `dasm_line_array_idx_from_code_off__linear_scan`,
//! `dasm_line_array_code_off_from_idx`) at d33d0a49 (MIT; Epic Games
//! Tools). The artifact cache around it is `Cache.zig`.

const std = @import("std");
const rstd = @import("rstd");
const inst_mod = @import("inst.zig");

const Allocator = std.mem.Allocator;
const Arch = rstd.arch.Arch;
const rdi = rstd.rdi;
const Syntax = inst_mod.Syntax;
const Namer = @import("../namer.zig").Namer;

/// `DASM_StyleFlags`.
pub const StyleFlags = packed struct(u32) {
    addresses: bool = false,
    code_bytes: bool = false,
    source_files_names: bool = false,
    source_lines: bool = false,
    symbol_names: bool = false,
    _: u27 = 0,
};

/// `DASM_Params`, with the debug info itself where the reference has its
/// key: the code's module's, or null.
pub const Params = struct {
    vaddr: u64 = 0,
    arch: Arch = .x64,
    style_flags: StyleFlags = .{},
    syntax: Syntax = .intel,
    base_vaddr: u64 = 0,
    rdi: ?*const rdi.Parsed = null,
    /// Names an address of the module where the debug info does not.
    namer: ?Namer = null,
};

/// `DASM_LineFlags`.
pub const LineFlags = packed struct(u32) {
    decorative: bool = false,
    _: u31 = 0,
};

/// `DASM_Line`: the code offset it is at, the address its instruction
/// jumps to, and its range in the text; and, not the reference's, the
/// number of the source line it shows, 0 for none.
pub const Line = struct {
    code_off: u32 = 0,
    flags: LineFlags = .{},
    addr: u64 = 0,
    text_min: usize = 0,
    text_max: usize = 0,
    src_line: u32 = 0,
};

/// A source line's text, as the caller can give it.
pub const SourceLine = union(enum) {
    /// The file is not there.
    missing,
    /// Not loaded yet: the disassembly is stale and made again later.
    pending,
    text: []const u8,
};

/// Where source lines come from: `line` gives line `num` (from 1) of the
/// file at `path`, in `a`.
pub const Sources = struct {
    ctx: ?*anyopaque = null,
    line: ?*const fn (ctx: ?*anyopaque, a: Allocator, path: []const u8, num: u32) Allocator.Error!SourceLine = null,
};

/// `DASM_Info`: the lines joined by line feeds, and the lines; `stale`
/// where a source line was not loaded yet, as the reference's artifact
/// asks again then.
pub const Info = struct {
    text: []u8 = &.{},
    lines: []Line = &.{},
    stale: bool = false,

    pub fn deinit(info: *Info, gpa: Allocator) void {
        gpa.free(info.text);
        gpa.free(info.lines);
        info.* = .{};
    }

    /// The text of line `i`.
    pub fn lineText(info: *const Info, i: usize) []const u8 {
        const l = info.lines[i];
        return info.text[l.text_min..l.text_max];
    }

    /// `dasm_line_array_idx_from_code_off__linear_scan`: the line of the
    /// instruction at code offset `off`, else the last decorative line at
    /// it, else 0.
    pub fn idxFromCodeOff(info: *const Info, off: u64) usize {
        var result: usize = 0;
        for (info.lines, 0..) |l, idx| {
            const next_off: u64 = if (idx + 1 < info.lines.len) info.lines[idx + 1].code_off else std.math.maxInt(u64);
            if (l.code_off <= off and off < next_off) {
                result = idx;
                if (!l.flags.decorative) break;
            }
        }
        return result;
    }

    /// `dasm_line_array_code_off_from_idx`.
    pub fn codeOffFromIdx(info: *const Info, idx: usize) u64 {
        return if (idx < info.lines.len) info.lines[idx].code_off else 0;
    }
};

const Builder = struct {
    gpa: Allocator,
    text: std.ArrayList(u8) = .empty,
    lines: std.ArrayList(Line) = .empty,

    fn push(b: *Builder, off: usize, flags: LineFlags, addr: u64, s: []const u8) Allocator.Error!void {
        return b.pushLine(off, flags, addr, 0, s);
    }

    fn pushLine(b: *Builder, off: usize, flags: LineFlags, addr: u64, src_line: u32, s: []const u8) Allocator.Error!void {
        if (b.lines.items.len != 0) try b.text.append(b.gpa, '\n');
        const min = b.text.items.len;
        try b.text.appendSlice(b.gpa, s);
        try b.lines.append(b.gpa, .{ .code_off = std.math.lossyCast(u32, off), .flags = flags, .addr = addr, .text_min = min, .text_max = b.text.items.len, .src_line = src_line });
    }
};

/// The disassembly of `data`, the code at `params.vaddr`, in `gpa`
/// (`Info.deinit` frees it).
pub fn fromCode(gpa: Allocator, params: Params, data: []const u8, sources: Sources) Allocator.Error!Info {
    var scratch_state: std.heap.ArenaAllocator = .init(gpa);
    defer scratch_state.deinit();
    const scratch = scratch_state.allocator();
    var b: Builder = .{ .gpa = gpa };
    errdefer b.text.deinit(gpa);
    errdefer b.lines.deinit(gpa);
    var stale = false;
    const sf = params.style_flags;

    var last_file: ?u32 = null;
    var last_line: ?struct { unit: u64, idx: u64 } = null;
    var off: usize = 0;
    while (off < data.len) {
        const inst = try inst_mod.fromCode(scratch, params.arch, params.vaddr +% off, data[off..], params.syntax);
        if (inst.size == 0) break;

        // the source file and line, from the address's line info
        if (sf.source_files_names or sf.source_lines) if (params.rdi) |r| {
            const voff = params.vaddr +% off -% params.base_vaddr;
            const unit_idx = r.unitIdxFromVoff(voff);
            const unit = r.element(.units, unit_idx);
            const lt = rdi.lines.parsedFromLineTable(r, r.element(.line_tables, unit.line_table_idx));
            const line_idx = rdi.lines.lineInfoIdxFromVoff(lt, voff);
            if (line_idx < lt.count) {
                const line = lt.lines.get(line_idx);
                const file = r.element(.source_files, line.file_idx);
                const path = r.stringFromIdx(file.normal_full_path_string_idx);
                if (last_file != line.file_idx) {
                    if (sf.source_files_names and file.normal_full_path_string_idx != 0 and path.len != 0) {
                        try b.push(off, .{ .decorative = true }, 0, try scratch.print("> {s}", .{path}));
                    }
                    if (sf.source_files_names and file.normal_full_path_string_idx == 0) {
                        try b.push(off, .{ .decorative = true }, 0, ">");
                    }
                    last_file = line.file_idx;
                }
                const same_line = if (last_line) |l| l.unit == unit_idx and l.idx == line_idx else false;
                if (!same_line and file.normal_full_path_string_idx != 0 and sf.source_lines and path.len != 0) {
                    if (sources.line) |get| switch (try get(sources.ctx, scratch, path, line.line_num)) {
                        .missing => {},
                        .pending => stale = true,
                        .text => |t| {
                            const trimmed = std.mem.trim(u8, t, " \t\r\n");
                            if (trimmed.len != 0) try b.pushLine(off, .{ .decorative = true }, 0, line.line_num, try scratch.print("> {s}", .{trimmed}));
                        },
                    };
                    last_line = .{ .unit = unit_idx, .idx = line_idx };
                }
            }
        };

        // the instruction's line
        var line_text: std.ArrayList(u8) = .empty;
        if (sf.addresses) {
            const at = params.vaddr +% off;
            try line_text.appendSlice(scratch, if (params.rdi != null) "  " else "");
            if (params.arch.byteSize() == 4) try line_text.print(scratch, "0x{x:0>8}  ", .{at}) else try line_text.print(scratch, "0x{x:0>16}  ", .{at});
        }
        if (sf.code_bytes) {
            try line_text.append(scratch, '{');
            var byte_idx: usize = 0;
            while (byte_idx < inst.size or byte_idx < 16) : (byte_idx += 1) {
                if (byte_idx < inst.size) {
                    try line_text.print(scratch, "{x:0>2}{s} ", .{ data[off + byte_idx], if (byte_idx == inst.size - 1) "}" else "" });
                } else if (byte_idx < 8) {
                    try line_text.appendSlice(scratch, "   ");
                }
            }
            try line_text.append(scratch, ' ');
        }
        try line_text.appendSlice(scratch, inst.string);
        if (inst.dst_vaddr != 0 and sf.symbol_names) {
            const voff = inst.dst_vaddr -% params.base_vaddr;
            var name: []const u8 = "";
            if (params.rdi) |r| {
                const scope_idx = r.scopeIdxFromVoff(voff);
                if (scope_idx != 0) name = r.nameFromProcedure(r.element(.procedures, r.element(.scopes, scope_idx).proc_idx));
            }
            if (name.len == 0) if (params.namer) |n| {
                name = try n.name(scratch, voff) orelse "";
            };
            if (name.len != 0) try line_text.print(scratch, " ({s})", .{name});
        }
        try b.push(off, .{}, inst.dst_vaddr, line_text.items);
        off += inst.size;
    }
    return .{ .text = try b.text.toOwnedSlice(gpa), .lines = try b.lines.toOwnedSlice(gpa), .stale = stale };
}
