//! The names a module's image exports, for its addresses where no debug
//! info names them, as Windows's own engine does (#697). Not the
//! reference's.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const Ctrl = @import("Ctrl.zig");

const Allocator = std.mem.Allocator;
const coff = std.coff;
const pe = rstd.pe;
const Handle = types.Handle;

/// The most of an export directory read.
const max_directory = 1 << 24;

pub const Export = struct { voff: u32, name: []const u8 };

/// The exports of the image at `base` in `process`, by offset, read from
/// its memory into `arena`; none where they do not read. A forwarded one is
/// another module's and left out; one by ordinal alone has no name.
pub fn read(c: *Ctrl, arena: Allocator, process: Handle, base: u64) Allocator.Error![]const Export {
    const lfanew = value(u32, c, process, base + 0x3c) orelse return &.{};
    const at = base + lfanew + 4 + @sizeOf(coff.Header);
    const magic = value(coff.OptionalHeader.Magic, c, process, at) orelse return &.{};
    const dir = switch (magic) {
        .@"PE32+" => directory(coff.OptionalHeader.@"PE32+", c, process, at),
        .PE32 => directory(coff.OptionalHeader.PE32, c, process, at),
        else => null,
    } orelse return &.{};
    if (dir.size == 0 or dir.size > max_directory) return &.{};
    const raw = try arena.alloc(u8, dir.size);
    if (c.read(process, base + dir.virtual_address, raw) != raw.len) return &.{};
    return fromDirectory(arena, raw, dir.virtual_address);
}

/// The first data directory after the optional header `Header` at `vaddr`;
/// null for none.
fn directory(comptime Header: type, c: *Ctrl, process: Handle, vaddr: u64) ?coff.ImageDataDirectory {
    const header = value(Header, c, process, vaddr) orelse return null;
    if (header.number_of_rva_and_sizes == 0) return null;
    return value(coff.ImageDataDirectory, c, process, vaddr + @sizeOf(Header));
}

/// The exports of the directory `raw`, which is at offset `voff` of its
/// image and holds its tables and names, as linkers write it.
pub fn fromDirectory(arena: Allocator, raw: []const u8, voff: u32) Allocator.Error![]const Export {
    const size: u32 = @intCast(raw.len);
    if (raw.len < @sizeOf(coff.ExportDirectoryTable)) return &.{};
    const table: *align(1) const coff.ExportDirectoryTable = @ptrCast(raw.ptr);
    for ([_]u32{ table.export_address_table_rva, table.name_pointer_table_rva, table.ordinal_table_rva }) |rva| {
        if (rva != 0 and (rva < voff or rva - voff >= size)) return &.{};
    }
    // the directory as the one section of a file
    var section = std.mem.zeroes(coff.SectionHeader);
    section.virtual_address = voff;
    section.virtual_size = size;
    const got = pe.exportsFromData(arena, &.{section}, raw, .{ .min = 0, .max = size }, .{ .min = voff, .max = @as(u64, voff) + size }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.BadOrdinal => return &.{},
    };
    var out: std.ArrayList(Export) = try .initCapacity(arena, got.exports.len);
    for (got.exports) |e| {
        if (e.voff == 0 or e.forwarder.len != 0) continue;
        out.appendAssumeCapacity(.{ .voff = @intCast(e.voff), .name = e.name });
    }
    std.mem.sort(Export, out.items, {}, before);
    return out.items;
}

/// By offset; of several there a named one first, and by name.
fn before(_: void, a: Export, b: Export) bool {
    if (a.voff != b.voff) return a.voff < b.voff;
    if ((a.name.len == 0) != (b.name.len == 0)) return a.name.len != 0;
    return std.mem.lessThan(u8, a.name, b.name);
}

/// The export at or before `voff`; null where there is none, where it has no
/// name, and where `pdatas`, the image's function table, says that another
/// function begins between the two.
pub fn nearest(list: []const Export, pdatas: []const u8, voff: u64) ?Export {
    const n = std.sort.upperBound(Export, list, voff, order);
    if (n == 0) return null;
    var i = n - 1;
    while (i > 0 and list[i - 1].voff == list[i].voff) i -= 1;
    const e = list[i];
    if (e.name.len == 0) return null;
    return if (lastBegin(pdatas, voff) > e.voff) null else e;
}

fn order(voff: u64, e: Export) std.math.Order {
    return std.math.order(voff, e.voff);
}

/// Where the last function of `pdatas` that begins at or before `voff`
/// begins; 0 for none.
fn lastBegin(pdatas: []const u8, voff: u64) u64 {
    var lo: u64 = 0;
    var hi: u64 = pdatas.len / @sizeOf(pe.format.IntelPdata);
    var out: u64 = 0;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const e = pe.pdata.entry(pdatas, mid) orelse break;
        if (e.voff_first <= voff) {
            out = e.voff_first;
            lo = mid + 1;
        } else hi = mid;
    }
    return out;
}

fn value(comptime T: type, c: *Ctrl, process: Handle, vaddr: u64) ?T {
    var out: T = undefined;
    const bytes = std.mem.asBytes(&out);
    return if (c.read(process, vaddr, bytes) == bytes.len) out else null;
}
