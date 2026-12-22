//! An evaluation context: what the reference keeps in its thread-local
//! `e_base_ctx`, `e_ir_ctx`, `e_interpret_ctx` and `e_cache`, passed by
//! pointer instead. The caller fills `base` (the stopped thread, its
//! modules and their debug information, and the hooks that read memory
//! and registers), then calls `selectBase`, which resets the caches, as
//! `e_select_base_ctx` does. Ported from the RAD Debugger's
//! `eval/eval_core.h` and `eval/eval_core.c` ("Evaluation Context",
//! "Cache Creation & Selection") at d33d0a49 (MIT; Epic Games Tools).
// cspell:ignore voff

const std = @import("std");
const rstd = @import("rstd");
const core = @import("core.zig");
const match_ = @import("match.zig");

const Allocator = std.mem.Allocator;
const Ctx = @This();
const TypeKey = core.TypeKey;
const Space = core.Space;
const Range = core.Range;

/// `E_SpaceGenFunction`, `E_SpaceReadFunction`, `E_SpaceWriteFunction`:
/// how the evaluator reaches the spaces its values are offsets into
/// (process memory, register blocks). `user` is passed back to each.
pub const SpaceHooks = struct {
    user: ?*anyopaque = null,
    /// A number that changes when what `space` holds changes.
    gen: ?*const fn (user: ?*anyopaque, space: Space) u64 = null,
    /// Reads `range` of `space` into `out` (`range.len()` bytes); false
    /// where it cannot be read.
    read: ?*const fn (user: ?*anyopaque, space: Space, out: []u8, info: ?*core.SpaceRangeInfo, range: Range) bool = null,
    /// Writes `in` to `range` of `space`; false where it cannot.
    write: ?*const fn (user: ?*anyopaque, space: Space, in: []const u8, range: Range) bool = null,
};

/// `E_BaseCtx`.
pub const Base = struct {
    // the stopped thread
    thread_ip_voff: u64 = 0,
    thread_reg_space: Space = .{},
    thread_process_space: Space = .{},
    thread_arch: core.Arch = .null,
    thread_unwind_count: u64 = 0,

    // the debug information of the modules
    dbg_infos: []const core.DbgInfo = &.{},
    primary_dbg_info: *const core.DbgInfo = &dbg_info_nil,

    // the modules
    modules: []const core.Module = &.{},
    primary_module: *const core.Module = &module_nil,

    spaces: SpaceHooks = .{},
    /// The name lookup across the debug information (the reference's
    /// `di_match_from_string`); `match.zig`'s over `dbg_infos` where null.
    match: ?match_.MatchFn = null,
    match_user: ?*anyopaque = null,
};

/// `e_dbg_info_nil`.
pub const dbg_info_nil: core.DbgInfo = .{};
/// `e_module_nil`.
pub const module_nil: core.Module = .{};

/// `E_ConsTypeNode`.
pub const ConsTypeNode = struct {
    key: TypeKey,
    params: core.ConsTypeParams,
    byte_size: u64,
};

/// `E_MemberCacheNode`.
pub const MemberCacheNode = struct {
    members: []const core.Member = &.{},
    by_name: std.StringHashMapUnmanaged(u64) = .empty,
    filtered: std.StringHashMapUnmanaged([]const core.Member) = .empty,
};

/// `E_EnumValCacheNode`.
pub const EnumValCacheNode = struct {
    is_enum: bool = false,
    by_name: std.StringHashMapUnmanaged(u64) = .empty,
    filtered: std.StringHashMapUnmanaged([]const core.EnumVal) = .empty,
};

gpa: Allocator,
arena_state: std.heap.ArenaAllocator,
base: Base = .{},

// [types] constructed types, by key and by content (`e_type_key_cons_`)
cons_id_gen: u32 = 0,
cons_by_key: std.AutoHashMapUnmanaged(TypeKey, *ConsTypeNode) = .empty,
cons_by_content: std.AutoHashMapUnmanaged(u64, std.ArrayList(*ConsTypeNode)) = .empty,
// [types] unpacked types, members and enum values
type_cache: std.AutoHashMapUnmanaged(TypeKey, *const core.Type) = .empty,
member_cache: std.AutoHashMapUnmanaged(TypeKey, *MemberCacheNode) = .empty,
enum_val_cache: std.AutoHashMapUnmanaged(TypeKey, *EnumValCacheNode) = .empty,

/// `e_cache->thread_ip_procedure`.
thread_ip_procedure: rstd.rdi.format.Symbol = .{},

/// `e_cache_alloc`.
pub fn init(gpa: Allocator) Ctx {
    return .{ .gpa = gpa, .arena_state = .init(gpa) };
}

/// `e_cache_release`.
pub fn deinit(c: *Ctx) void {
    c.arena_state.deinit();
}

/// The cache's arena, reset by `selectBase`.
pub fn arena(c: *Ctx) Allocator {
    return c.arena_state.allocator();
}

/// `e_select_base_ctx`: `base` selected, and the evaluation cache reset.
pub fn selectBase(c: *Ctx, base: Base) void {
    _ = c.arena_state.reset(.retain_capacity);
    c.base = base;
    c.cons_id_gen = 0;
    c.cons_by_key = .empty;
    c.cons_by_content = .empty;
    c.type_cache = .empty;
    c.member_cache = .empty;
    c.enum_val_cache = .empty;
    c.thread_ip_procedure = c.base.primary_dbg_info.rdi.procedureFromVoff(c.base.thread_ip_voff);
}

/// `e_dbg_info_from_module`.
pub fn dbgInfoFromModule(c: *const Ctx, module: *const core.Module) *const core.DbgInfo {
    if (0 < module.dbg_info_num and module.dbg_info_num <= c.base.dbg_infos.len) return &c.base.dbg_infos[module.dbg_info_num - 1];
    return &dbg_info_nil;
}

/// `e_dbg_info_from_type_key`.
pub fn dbgInfoFromTypeKey(c: *const Ctx, key: TypeKey) *const core.DbgInfo {
    const num = key.u32s[2];
    if (key.kind == .ext and 0 < num and num <= c.base.dbg_infos.len) return &c.base.dbg_infos[num - 1];
    return &dbg_info_nil;
}

/// The RDI of debug information number `num` (from 1), if there is one.
pub fn rdiFromNum(c: *const Ctx, num: u32) ?*const rstd.rdi.Parsed {
    if (0 < num and num <= c.base.dbg_infos.len) return c.base.dbg_infos[num - 1].rdi;
    return null;
}

/// `e_space_gen`.
pub fn spaceGen(c: *const Ctx, space: Space) u64 {
    const f = c.base.spaces.gen orelse return 0;
    return f(c.base.spaces.user, space);
}

/// `e_space_read`: `range` of `space` into `out`, which must hold
/// `range.len()` bytes.
pub fn spaceRead(c: *const Ctx, space: Space, out: []u8, info: ?*core.SpaceRangeInfo, range: Range) bool {
    const f = c.base.spaces.read orelse return false;
    return f(c.base.spaces.user, space, out, info, range);
}

/// `e_space_write`.
pub fn spaceWrite(c: *const Ctx, space: Space, in: []const u8, range: Range) bool {
    const f = c.base.spaces.write orelse return false;
    return f(c.base.spaces.user, space, in, range);
}

/// `di_match_from_string`, through `base.match` or `match.zig`.
pub fn matchName(c: *Ctx, name: []const u8, match_index: u32, unit_idx: u32, flags: match_.Flags) match_.Match {
    if (c.base.match) |f| return f(c.base.match_user, name, match_index, unit_idx, flags);
    return match_.fromString(c, name, match_index, unit_idx, flags);
}
