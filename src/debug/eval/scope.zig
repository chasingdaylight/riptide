//! An evaluation scope: the contexts an evaluation at a stopped thread
//! needs (its modules and their debug information, the names of its
//! registers and locals, its bases), built and selected. Ported from the
//! RAD Debugger's `dbg_engine/dbg_engine_ctrl.c`
//! (`d_ctrl_thread__eval_scope_begin`) and `dbg_engine/dbg_engine_core.c`
//! (the register name tables of `d_init`) at d33d0a49 (MIT; Epic Games
//! Tools), without what reaches into the engine: the caller describes the
//! thread and gives the hooks that read its spaces.

const std = @import("std");
const rstd = @import("rstd");
const core = @import("core.zig");
const maps = @import("maps.zig");
const scope_maps = @import("scope_maps.zig");
const interpret = @import("interpret.zig");
const lenses_ = @import("lenses.zig");
const entry_values = @import("entry_values.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");
const Namer = @import("../namer.zig").Namer;

/// A module of the thread's process (or of another process the scope
/// sees), with its debug information.
pub const Module = struct {
    vaddr_range: core.Range,
    /// The module's path.
    name: []const u8 = "",
    /// Its debug information's path.
    dbg_info_path: []const u8 = "",
    rdi: *const rstd.rdi.Parsed = &core.rdi_nil,
    /// The space of the process it is loaded into.
    space: core.Space = .{},
    namer: ?Namer = null,
};

/// The stopped thread an evaluation is about.
pub const Thread = struct {
    arch: core.Arch,
    ip_vaddr: u64,
    /// The space of its register block.
    reg_space: core.Space,
    /// The space of its process's memory.
    process_space: core.Space,
    modules: []const Module,
    spaces: Ctx.SpaceHooks,
    /// Its thread-local storage for the module at its address, and its
    /// frame's canonical frame address; the interface's scope gives them
    /// (`rd_frame`), the engine's does not.
    tls_base: u64 = 0,
    cfa: u64 = 0,
    /// Its stack from its frame on, for what its function was given.
    frames: []const entry_values.Frame = &.{},
    /// Infers that from the code where the debug information does not say.
    infer: bool = true,
};

/// What the scope adds to the IR context, as the interface's scope does:
/// the engine's own scope has neither.
pub const Options = struct {
    /// Each a macro of its name.
    lenses: []const lenses_.Lens = &lenses_.table,
    /// Each an auto hook.
    type_views: []const lenses_.TypeView = &.{},
    /// The hook of a type no type view matched (`maps.AutoHookMap.fallback`).
    hook_fallback: @FieldType(maps.AutoHookMap, "fallback") = null,
};

/// `D_EvalScope`: what the selected contexts point at, in its allocator.
pub const Scope = struct {
    base: Ctx.Base,
    ir: Ctx.IrCtx,
    interp: interpret.InterpretCtx,
};

fn skipLastSlash(s: []const u8) []const u8 {
    const i = std.mem.findLastAny(u8, s, "/\\") orelse return s;
    return s[i + 1 ..];
}

/// The register names of `arch`, each to its code (from 1); the tables
/// `d_init` makes for `d_string2reg_from_arch`.
pub fn regsMapFromArch(a: Allocator, arch: core.Arch) Allocator.Error!*maps.NumMap {
    const m = try a.create(maps.NumMap);
    m.* = .{};
    const info = rstd.arch.infoFromArch(arch);
    for (info.names, 0..) |name, code| {
        if (code == 0 or name.len == 0) continue;
        try m.insert(a, name, code);
    }
    return m;
}

/// `d_ctrl_thread__eval_scope_begin`: the contexts for `thread`, made in
/// `a` (which must outlive the evaluations) and selected into `c`.
pub fn begin(c: *Ctx, a: Allocator, thread: Thread, options: Options) core.Error!*Scope {
    const scope = try a.create(Scope);

    // the modules and their debug information
    const count = @max(1, thread.modules.len);
    const modules = try a.alloc(core.Module, count);
    const dbg_infos = try a.alloc(core.DbgInfo, count);
    @memset(modules, .{});
    @memset(dbg_infos, .{});
    var primary_module: *const core.Module = &Ctx.module_nil;
    var primary_dbg_info: *const core.DbgInfo = &Ctx.dbg_info_nil;
    var thread_module: Module = .{ .vaddr_range = .{} };
    const module_from_name = try a.create(maps.NumMap);
    const dbg_info_from_name = try a.create(maps.NumMap);
    module_from_name.* = .{};
    dbg_info_from_name.* = .{};
    for (thread.modules, 0..) |mod, i| {
        const is_thread_module = mod.vaddr_range.min <= thread.ip_vaddr and thread.ip_vaddr < mod.vaddr_range.max;
        dbg_infos[i] = .{ .rdi = mod.rdi, .name = mod.dbg_info_path };
        try dbg_info_from_name.insert(a, mod.dbg_info_path, i + 1);
        try dbg_info_from_name.insert(a, skipLastSlash(mod.dbg_info_path), i + 1);
        modules[i] = .{
            .arch = thread.arch,
            .dbg_info_num = @intCast(i + 1),
            .vaddr_range = mod.vaddr_range,
            .space = mod.space,
            .name = mod.name,
            .namer = mod.namer,
        };
        try module_from_name.insert(a, mod.name, i + 1);
        try module_from_name.insert(a, skipLastSlash(mod.name), i + 1);
        if (is_thread_module and primary_module == &Ctx.module_nil) {
            primary_module = &modules[i];
            primary_dbg_info = &dbg_infos[i];
            thread_module = mod;
        }
    }
    // `d_voff_from_vaddr`: the thread's address in its module
    const ip_voff = thread.ip_vaddr -% thread_module.vaddr_range.min;

    scope.base = .{
        .thread_ip_voff = ip_voff,
        .thread_arch = thread.arch,
        .thread_reg_space = thread.reg_space,
        .thread_process_space = thread.process_space,
        .dbg_infos = dbg_infos,
        .primary_dbg_info = primary_dbg_info,
        .dbg_info_from_name_map = dbg_info_from_name,
        .modules = modules,
        .primary_module = primary_module,
        .module_from_name_map = module_from_name,
        .spaces = thread.spaces,
    };
    c.selectBase(scope.base);

    const macro_map = try a.create(maps.ExprMap);
    macro_map.* = .{};
    const auto_hook_map = try a.create(maps.AutoHookMap);
    auto_hook_map.* = .{ .fallback = options.hook_fallback };
    try lenses_.insertMacros(c, a, macro_map, options.lenses);
    try lenses_.insertTypeViews(c, a, auto_hook_map, options.type_views);
    scope.ir = .{
        .regs_map = try regsMapFromArch(a, thread.arch),
        .locals_map = try scope_maps.localsFromRdiVoff(a, primary_dbg_info.rdi, ip_voff),
        .member_map = try scope_maps.membersFromRdiVoff(a, primary_dbg_info.rdi, ip_voff),
        .macro_map = macro_map,
        .auto_hook_map = auto_hook_map,
    };
    try c.selectIr(scope.ir);

    scope.interp = .{
        .primary_space = primary_module.space,
        .reg_arch = primary_module.arch,
        .reg_space = thread.reg_space,
        .module_base = thread_module.vaddr_range.min,
        .tls_base = thread.tls_base,
        .cfa = thread.cfa,
        .frames = thread.frames,
        .infer = thread.infer,
    };
    try interpret.selectInterpret(c, scope.interp, primary_dbg_info.rdi, ip_voff);
    return scope;
}
