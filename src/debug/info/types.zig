//! The debug-info cache's values: keys, events, matches and search items;
//! `dbg_info.h` of the RAD Debugger at d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const rstd = @import("rstd");

const rdi = rstd.rdi;

/// A debug-info file's key, made from its path and time stamp; `DI_Key`.
pub const Key = extern struct {
    u64: [2]u64 = .{ 0, 0 },

    pub const zero: Key = .{};

    pub fn eql(a: Key, b: Key) bool {
        return a.u64[0] == b.u64[0] and a.u64[1] == b.u64[1];
    }

    pub fn isZero(k: Key) bool {
        return k.eql(zero);
    }

    /// The key's bytes, for the artifact cache.
    pub fn bytes(k: *const Key) []const u8 {
        return std.mem.asBytes(k);
    }

    pub fn fromBytes(b: []const u8) Key {
        var k: Key = .{};
        @memcpy(std.mem.asBytes(&k)[0..@min(b.len, @sizeOf(Key))], b[0..@min(b.len, @sizeOf(Key))]);
        return k;
    }
};

/// `DI_EventKind`.
pub const EventKind = enum {
    conversion_started,
    conversion_ended,
    /// Not the reference's: a file that is missing, or whose converter
    /// failed, so that a caller waiting for it learns why it got nothing.
    conversion_failed,
    /// Not the reference's: a missing PDB of the symbol cache asked of the
    /// servers (#387), in `string` its path; then it came, or no server had it.
    download_started,
    download_ended,
    download_failed,
};

/// `DI_Event`: what happened, and to which RDI path.
pub const Event = struct {
    kind: EventKind,
    string: []const u8,
};

/// `DI_MatchFlags`.
pub const MatchFlags = packed struct(u32) {
    allow_other_debug_infos: bool = false,
    global_vars: bool = false,
    thread_vars: bool = false,
    procedures: bool = false,
    constants: bool = false,
    types: bool = false,
    _: u26 = 0,

    pub const all_symbols: MatchFlags = .{ .global_vars = true, .thread_vars = true, .procedures = true, .constants = true, .types = true };
};

/// `DI_Match`: a name found in a debug info's name maps.
pub const Match = struct {
    key: Key = .{},
    section_kind: rdi.SectionKind = .null,
    idx: u32 = 0,
    count: u32 = 0,
};

/// `DI_SearchItem`: an element whose name holds every part of a query.
pub const SearchItem = struct {
    idx: u64,
    key: Key,
    /// The bytes of the name the query's parts do not cover.
    missed_size: u64,
};
