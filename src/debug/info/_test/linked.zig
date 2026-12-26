//! An image with DWARF made into the pair `objcopy --only-keep-debug` and
//! `--strip-debug --add-gnu-debuglink` make of it.

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const pe = rstd.pe;

/// The section whose name and bytes the link takes; DWARF 5's.
const taken = ".debug_str_offsets";

/// `whole` without its DWARF, naming the file `name`, whose bytes are
/// `whole`'s.
pub fn stripped(arena: Allocator, whole: []const u8, name: []const u8) ![]u8 {
    const out = try arena.dupe(u8, whole);
    const info: pe.BinInfo = try .init(arena, whole);
    const strings = info.string_table_range.of(out);
    const at = std.mem.find(u8, strings, taken ++ "\x00") orelse return error.NoSection;
    for (info.sections, 0..) |*s, i| {
        const section = info.sectionName(whole, i);
        if (!std.mem.startsWith(u8, section, ".debug_")) continue;
        const bytes = out[s.pointer_to_raw_data..][0..s.size_of_raw_data];
        if (std.mem.eql(u8, section, taken)) {
            const crc_at = std.mem.alignForward(usize, name.len + 1, 4);
            @memset(bytes[0 .. crc_at + 4], 0);
            @memcpy(bytes[0..name.len], name);
            std.mem.writeInt(u32, bytes[crc_at..][0..4], std.hash.Crc32.hash(whole), .little);
        } else {
            @memset(bytes, 0);
            const header = std.mem.find(u8, out, std.mem.asBytes(s)) orelse return error.NoSection;
            @memcpy(out[header..][0..8], "gone\x00\x00\x00\x00");
        }
    }
    const link = rstd.dwarf.debug_link.section_name ++ "\x00";
    const start = strings.ptr - out.ptr + at;
    @memcpy(out[start..][0..link.len], link);
    return out;
}
