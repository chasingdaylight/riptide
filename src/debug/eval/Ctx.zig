//! An evaluation context: what the reference keeps in its thread-local
//! `e_base_ctx`, `e_ir_ctx`, `e_interpret_ctx` and `e_cache`, passed by
//! pointer instead. The caller fills `base` (the stopped thread, its
//! modules and their debug information, and the hooks that read memory
//! and registers), then calls `selectBase`, which resets the caches, as
//! `e_select_base_ctx` does. Ported from the RAD Debugger's
//! `eval/eval_core.h` and `eval/eval_core.c` ("Evaluation Context",
//! "Cache Creation & Selection") at d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const rstd = @import("rstd");
const core = @import("core.zig");
const match_ = @import("match.zig");
const maps = @import("maps.zig");
const interpret_ = @import("interpret.zig");
const lens_links = @import("types/lens_links.zig");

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
    /// Each debug information's number by its path and file name.
    dbg_info_from_name_map: *const maps.NumMap = &maps.NumMap.nil,

    // the modules
    modules: []const core.Module = &.{},
    primary_module: *const core.Module = &module_nil,
    /// Each module's number (from 1) by its path and file name.
    module_from_name_map: *const maps.NumMap = &maps.NumMap.nil,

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

/// `e_ir_ctx`, set by `selectIr`.
ir: IrCtx = .{},
/// `e_interpret_ctx`, set by `selectInterpret`.
interp: interpret_.InterpretCtx = .{},

// [ir] generation options
disallow_autohooks: bool = false,
disallow_chained_fastpaths: bool = false,
wildcard_insts: []const maps.AutoHookWildcardInst = &.{},
// [ir] expressions being expanded, and the hooks of each type
used_exprs: std.AutoHashMapUnmanaged(*const core.Expr, u32) = .empty,
type_auto_hooks: std.AutoHashMapUnmanaged(TypeKey, []const maps.AutoHookMatch) = .empty,
// [ir] string IDs
string_id_gen: u64 = 0,
id_from_string: std.StringHashMapUnmanaged(u64) = .empty,
string_from_id: std.AutoHashMapUnmanaged(u64, []const u8) = .empty,

// [cache] evaluation bundles by key and by parent and string
key_id_gen: u64 = 0,
bundles_by_key: std.AutoHashMapUnmanaged(u64, *Bundle) = .empty,
bundles_by_string: std.HashMapUnmanaged(BundleName, std.ArrayList(*Bundle), BundleNameContext, 80) = .empty,
parent_keys: std.ArrayList(core.Key) = .empty,
// [locals / members] maps by debug information and address
locals_maps: std.AutoHashMapUnmanaged(MapsKey, *const maps.NumMap) = .empty,
member_maps: std.AutoHashMapUnmanaged(MapsKey, *const maps.NumMap) = .empty,
/// [entry values] functions decoded, by their address (`entry_values.zig`)
functions: std.AutoHashMapUnmanaged(u64, *const rstd.unwind.entry.Function) = .empty,
/// and modules' function tables, by the module's address
unwind_tables: std.AutoHashMapUnmanaged(u64, ?[]const u8) = .empty,
/// [linked nodes] where the elements of a container are (`lens_links.zig`),
/// kept so that each element shown does not walk it again
walks: std.AutoHashMapUnmanaged(WalkKey, lens_links.Found) = .empty,

/// What a walk over linked nodes gave, while the memory is the same.
pub const WalkKey = struct {
    space: Space,
    gen: u64,
    first: u64,
    links: [2]?u64,
    value: u64,
};

/// `E_IRCtx`: the names an expression's identifiers resolve to.
pub const IrCtx = struct {
    regs_map: *const maps.NumMap = &maps.NumMap.nil,
    /// Locals of `base.primary_module` at the thread's address.
    locals_map: *const maps.NumMap = &maps.NumMap.nil,
    /// Members of the procedure's type at the thread's address.
    member_map: *const maps.NumMap = &maps.NumMap.nil,
    macro_map: ?*maps.ExprMap = null,
    auto_hook_map: ?*const maps.AutoHookMap = null,
};

/// `E_CacheBundleFlags`.
pub const BundleFlag = struct {
    pub const parse: u32 = 1 << 0;
    pub const irtree: u32 = 1 << 1;
    pub const bytecode: u32 = 1 << 2;
    pub const interpret: u32 = 1 << 3;
};

/// `E_CacheBundle`: one evaluation's stages, made as they are asked for.
pub const Bundle = struct {
    flags: u32 = 0,
    key: core.Key = .{},
    parent_key: core.Key = .{},
    string: []const u8 = "",
    parse: core.Parse = .{},
    irtree: core.IrTreeAndType = .{},
    bytecode: []const u8 = "",
    interpretation: core.Interpretation = .{},
    space_gen: u64 = 0,
    msgs: core.MsgList = .{},
};

/// `e_cache_bundle_nil`.
pub var bundle_nil: Bundle = .{};

/// A bundle's parent and string.
pub const BundleName = struct { parent: u64, string: []const u8 };

pub const BundleNameContext = struct {
    pub fn hash(_: BundleNameContext, k: BundleName) u64 {
        return std.hash.Wyhash.hash(k.parent, k.string);
    }
    pub fn eql(_: BundleNameContext, a: BundleName, b: BundleName) bool {
        return a.parent == b.parent and std.mem.eql(u8, a.string, b.string);
    }
};

/// The debug information (its number) and address a locals or members
/// map is for.
pub const MapsKey = struct { dbg_info_num: u64, voff: u64 };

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
    c.ir = .{};
    c.interp = .{};
    c.disallow_autohooks = false;
    c.disallow_chained_fastpaths = false;
    c.wildcard_insts = &.{};
    c.used_exprs = .empty;
    c.type_auto_hooks = .empty;
    c.string_id_gen = 0;
    c.id_from_string = .empty;
    c.string_from_id = .empty;
    c.key_id_gen = 0;
    c.bundles_by_key = .empty;
    c.bundles_by_string = .empty;
    c.parent_keys = .empty;
    c.locals_maps = .empty;
    c.member_maps = .empty;
    c.functions = .empty;
    c.unwind_tables = .empty;
    c.walks = .empty;
}

/// `e_select_ir_ctx`: an empty macro map where there is none.
pub fn selectIr(c: *Ctx, ir: IrCtx) Allocator.Error!void {
    c.ir = ir;
    if (c.ir.macro_map == null) {
        const m = try c.arena().create(maps.ExprMap);
        m.* = .{};
        c.ir.macro_map = m;
    }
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
/// `range.len()` bytes. The debug information's constant data is read
/// here; every other space through the hooks (the reference reads files
/// and its hash store itself).
pub fn spaceRead(c: *const Ctx, space: Space, out: []u8, info: ?*core.SpaceRangeInfo, range: Range) bool {
    if (space.kind == core.SpaceKind.debug_constant_data) {
        const rdi = c.rdiFromNum(@truncate(space.u64s[0])) orelse return false;
        const data = rdi.table(.locations_constant_data).data;
        if (range.min > data.len) return false;
        const got = data[@intCast(range.min)..@intCast(@min(range.max, data.len))];
        const n = @min(got.len, out.len);
        @memcpy(out[0..n], got[0..n]);
        return got.len == range.len();
    }
    const f = c.base.spaces.read orelse return false;
    return f(c.base.spaces.user, space, out, info, range);
}

/// `e_space_write`.
pub fn spaceWrite(c: *const Ctx, space: Space, in: []const u8, range: Range) bool {
    const f = c.base.spaces.write orelse return false;
    return f(c.base.spaces.user, space, in, range);
}

/// `di_match_from_string`, through `base.match` or `match.zig`.
pub fn matchName(c: *Ctx, name: []const u8, match_index: u32, unit_idx: u32, flags: match_.Flags, target: *const core.DbgInfo) match_.Match {
    if (c.base.match) |f| return f(c.base.match_user, name, match_index, unit_idx, flags, target);
    return match_.fromString(c, name, match_index, unit_idx, flags, target);
}
