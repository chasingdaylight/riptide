//! The locals and members in scope at an address: name maps built from a
//! module's RDI, and their cache. Ported from the RAD Debugger's
//! `eval/eval_core.c` ("Debug-Info-Driven Map Building Functions",
//! "locals/members maps") at d33d0a49 (MIT; Epic Games Tools).
// cspell:ignore voff dbgi

const std = @import("std");
const rstd = @import("rstd");
const core = @import("core.zig");
const maps = @import("maps.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");
const Parsed = rstd.rdi.Parsed;
const NumMap = maps.NumMap;

/// `e_push_locals_map_from_rdi_voff`: each local's index plus one, by
/// name, from the tightest scope at `voff` (and at `voff - 1`, a call's
/// return address being past its scope) out through its parents.
pub fn localsFromRdiVoff(a: Allocator, rdi: *const Parsed, voff: u64) Allocator.Error!*NumMap {
    var tasks: std.ArrayList(u64) = .empty;
    defer tasks.deinit(a);

    const tightest = rdi.scopeIdxFromVoff(voff);
    try tasks.append(a, tightest);
    if (voff > 0) {
        const prev = rdi.scopeIdxFromVoff(voff - 1);
        if (prev != tightest) try tasks.append(a, prev);
    }
    // the parents, up to the nil scope (and not around a loop)
    var idx: u64 = rdi.element(.scopes, tightest).parent_scope_idx;
    var steps: usize = 0;
    const scope_count = rdi.table(.scopes).len;
    while (idx != 0 and idx < scope_count and steps < scope_count) : (steps += 1) {
        try tasks.append(a, idx);
        idx = rdi.element(.scopes, idx).parent_scope_idx;
    }

    const map = try a.create(NumMap);
    map.* = .{};
    for (tasks.items) |scope_idx| {
        const scope = rdi.element(.scopes, scope_idx);
        var local_idx = scope.local_first;
        while (local_idx < scope.local_first +| scope.local_count) : (local_idx += 1) {
            const local = rdi.element(.local_variables, local_idx);
            try map.insert(a, rdi.stringFromIdx(local.name_string_idx), @as(u64, local_idx) + 1);
        }
    }
    return map;
}

/// `e_push_member_map_from_rdi_voff`: the data members, numbered from 1,
/// of the type whose method holds `voff`.
pub fn membersFromRdiVoff(a: Allocator, rdi: *const Parsed, voff: u64) Allocator.Error!*NumMap {
    const scope = rdi.scopeFromVoff(voff);
    const procedure = rdi.element(.procedures, scope.proc_idx);
    const udt = rdi.containerUdtFromProcedure(procedure);
    const map = try a.create(NumMap);
    map.* = .{};
    if (udt.flags & rstd.rdi.types.UdtFlags.enum_members == 0) {
        var num: u64 = 1;
        var member_idx = udt.member_first;
        while (member_idx < udt.member_first +| udt.member_count) : (member_idx += 1) {
            const m = rdi.element(.members, member_idx);
            if (m.kind != .data_field) continue;
            try map.insert(a, rdi.stringFromIdx(m.name_string_idx), num);
            num += 1;
        }
    }
    return map;
}

/// `e_locals_map_from_dbgi_key_voff`: by the debug information's number.
pub fn localsMap(c: *Ctx, dbg_info_num: u32, voff: u64) Allocator.Error!*const NumMap {
    const key: Ctx.MapsKey = .{ .dbg_info_num = dbg_info_num, .voff = voff };
    if (c.locals_maps.get(key)) |m| return m;
    const m = try localsFromRdiVoff(c.arena(), c.rdiFromNum(dbg_info_num) orelse &core.rdi_nil, voff);
    try c.locals_maps.put(c.arena(), key, m);
    return m;
}

/// `e_member_map_from_dbgi_key_voff`.
pub fn memberMap(c: *Ctx, dbg_info_num: u32, voff: u64) Allocator.Error!*const NumMap {
    const key: Ctx.MapsKey = .{ .dbg_info_num = dbg_info_num, .voff = voff };
    if (c.member_maps.get(key)) |m| return m;
    const m = try membersFromRdiVoff(c.arena(), c.rdiFromNum(dbg_info_num) orelse &core.rdi_nil, voff);
    try c.member_maps.put(c.arena(), key, m);
    return m;
}
