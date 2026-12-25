//! Identifiers: resolved by the rule's paths in order (wildcard instances,
//! `$`, members of the parent, members of `this`, locals, `true` and
//! `false`, built-in types, the debug information, registers, macros), a
//! qualifier (`local:`, `reg:`, a module or unit name) limiting them.
//! Ported from the RAD Debugger's `eval/eval_ir.c` (the leaf identifier
//! case of `e_push_irtree_and_type_from_expr`) at d33d0a49 (MIT; Epic
//! Games Tools).

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core.zig");
const build = @import("builder.zig");
const lower = @import("lower.zig");
const location = @import("location.zig");
const gen = @import("gen.zig");
const keys = @import("../types/keys.zig");
const cache = @import("../types/cache.zig");
const parse = @import("../parse.zig");
const strings = @import("../strings.zig");
const match_ = @import("../match.zig");
const entry_values = @import("../entry_values.zig");

const Ctx = @import("../Ctx.zig");
const Expr = core.Expr;
const IrTreeAndType = core.IrTreeAndType;
const TypeKey = core.TypeKey;
const Error = core.Error;
const Path = gen.Path;
const loc_ = rstd.rdi.location;

/// What a path mapped the identifier to.
const Mapped = struct {
    string: []const u8,
    redirected: []const u8,
    string_mapped: bool = false,
    implicit_member: bool = false,
    generated: bool = false,
    type_key: TypeKey = .{},
    dbg_info: *const core.DbgInfo = &Ctx.dbg_info_nil,
    location_module: *const core.Module = &Ctx.module_nil,
    location: loc_.Location = 0,
    bytecode_mode: core.Mode = .offset,
    bytecode_space: core.Space = .{},
    bytecode: []const u8 = "",
};

fn qualifierPath(qualifier: []const u8) ?Path {
    const table = [_]struct { []const u8, Path }{
        .{ "member", .implicit_this_member },
        .{ "local", .local },
        .{ "symbol", .debug_info_match },
        .{ "reg", .registers },
        .{ "query", .macros },
        .{ "macro", .macros },
    };
    for (table) |e| if (std.mem.eql(u8, qualifier, e[0])) return e[1];
    return null;
}

/// The leaf identifier case.
pub fn identifier(g: *gen.Gen, expr: *Expr, result: *IrTreeAndType) Error!void {
    const c = g.c;
    var m: Mapped = .{ .string = expr.string, .redirected = expr.string };
    const limit: ?Path = if (expr.qualifier.len != 0) qualifierPath(expr.qualifier) else null;

    for (g.rule) |path| {
        if (m.generated) break;
        const allowed = if (limit) |l| l == path else true;
        if (allowed) try resolvePath(g, expr, path, &m, result);

        // a location: its bytecode, in its module's space
        if (!m.generated and m.location != 0 and m.bytecode.len == 0) {
            const module = m.location_module;
            var oplist: core.OpList = .{};
            if (module != c.base.primary_module) try build.pushSetBaseOff(g.a, &oplist, module.vaddr_range.min);
            var loc_ops = try location.oplistFromLocation(g.a, m.dbg_info.rdi, m.location);
            build.concatInPlace(&oplist, &loc_ops);
            m.bytecode = try lower.bytecodeFromOplist(g.a, &oplist);
            m.bytecode_space = module.space;
            const kind = loc_.kind(m.location);
            if (kind == .constant_data_off) {
                m.bytecode_space = .make(core.SpaceKind.debug_constant_data);
                m.bytecode_space.u64s[0] = dbgInfoNum(c, m.dbg_info);
            }
            if (m.bytecode_mode == .null) m.bytecode_mode = switch (kind) {
                .val_bytecode_stream, .val_reg => .value,
                .addr_bytecode_stream, .addr_reg_plus_off, .addr_addr_reg_plus_off, .constant_data_off => .offset,
                else => .null,
            };
        }

        if (!m.generated and m.bytecode.len != 0) {
            m.generated = true;
            const root = try build.bytecodeNoCopy(g.a, m.bytecode);
            root.space = m.bytecode_space;
            result.root = root;
            result.type_key = m.type_key;
            result.mode = m.bytecode_mode;
        }

        // a type: a nil value of it
        if (!m.generated and !m.type_key.isZero()) {
            m.generated = true;
            result.root = try build.constU(g.a, 0);
            result.type_key = m.type_key;
            result.mode = .null;
        }
    }

    if (m.generated and m.implicit_member) {
        const access = try lower.irextMemberAccess(c, g.a, core.expr_nil, result, m.string);
        result.* = try g.subDefault(access);
    }
    if (!m.generated and !std.mem.eql(u8, m.string, "$")) {
        try result.msgs.pushPrint(g.a, .resolution_failure, expr.range, "`{s}` could not be found.", .{m.string});
    }
}

/// The number (from 1) of `dbg_info` in the context; 0 for none.
fn dbgInfoNum(c: *const Ctx, dbg_info: *const core.DbgInfo) u64 {
    for (c.base.dbg_infos, 0..) |*d, i| if (d == dbg_info) return i + 1;
    return 0;
}

fn resolvePath(g: *gen.Gen, expr: *Expr, path: Path, m: *Mapped, result: *IrTreeAndType) Error!void {
    const c = g.c;
    const parent = g.parent;
    switch (path) {
        .wildcard_inst => if (!m.generated and !m.string_mapped) {
            for (c.wildcard_insts) |inst| {
                if (!std.mem.eql(u8, inst.name, m.string)) continue;
                m.generated = true;
                result.* = try g.subDefault(inst.inst_expr);
                break;
            }
        },
        .parent_expr => if (!m.string_mapped and std.mem.eql(u8, m.string, "$")) {
            const p = parent orelse return;
            if (p.root.isNil() and p.msgs.first == null) return;
            // the first of the chain with a tree
            var p_tree = p;
            var it: ?*const IrTreeAndType = p;
            while (it) |prev| : (it = prev.prev) {
                p_tree = prev;
                if (!prev.root.isNil()) break;
            }
            m.string_mapped = true;
            m.generated = true;
            g.disallow_autohooks = true;
            const oplist = try lower.fromIrtree(c, g.a, p_tree.root);
            result.root = try build.bytecodeNoCopy(g.a, try lower.bytecodeFromOplist(g.a, &oplist));
            result.type_key = p_tree.type_key;
            result.mode = p_tree.mode;
            result.auto_hook = p_tree.auto_hook;
            var msgs = try p_tree.msgs.copy(g.a);
            result.msgs.concatInPlace(&msgs);
            result.prev = p_tree.prev;
        },
        .parent_expr_member => if (!m.string_mapped) {
            const p = parent orelse return;
            if (p.root.isNil()) return;
            var it: ?*const IrTreeAndType = p;
            while (it) |prev| : (it = prev.prev) {
                const access = try lower.irextMemberAccess(c, g.a, core.expr_nil, prev, m.string);
                const empty: IrTreeAndType = .{};
                var access_tree = try gen.irtreeAndTypeFromExpr(c, g.a, prev.prev orelse &empty, gen.default_rule, true, true, access);
                if (access_tree.root.isNil()) continue;
                m.string_mapped = true;
                const oplist = try lower.fromIrtree(c, g.a, access_tree.root);
                m.type_key = access_tree.type_key;
                m.bytecode = try lower.bytecodeFromOplist(g.a, &oplist);
                m.bytecode_mode = access_tree.mode;
                result.msgs.concatInPlace(&access_tree.msgs);
                if (!prev.auto_hook) break;
            }
        },
        .implicit_this_member => if (!m.string_mapped) {
            const module = c.base.primary_module;
            const rdi = c.dbgInfoFromModule(module).rdi;
            const udt = rdi.containerUdtFromProcedure(c.thread_ip_procedure);
            const node = rdi.element(.type_nodes, udt.self_type_idx);
            const container = keys.ext(keys.kindFromRdi(node.kind), udt.self_type_idx, module.dbg_info_num);
            const member = try cache.memberFromName(c, container, m.string);
            if (member.kind != .null) {
                m.implicit_member = true;
                m.redirected = "this";
            }
        },
        .local => if (!m.string_mapped) {
            const module = c.base.primary_module;
            const dbg_info = c.dbgInfoFromModule(module);
            const rdi = dbg_info.rdi;
            const local_num = c.ir.locals_map.get(m.redirected);
            if (local_num == 0) return;
            const local = rdi.element(.local_variables, local_num - 1);
            const node = rdi.element(.type_nodes, local.type_idx);
            m.type_key = keys.ext(keys.kindFromRdi(node.kind), local.type_idx, module.dbg_info_num);
            m.location = rdi.locationFromLocationVoff(local.location, c.base.thread_ip_voff);
            if (try entry_values.isUnknown(c, rdi, m.location)) m.location = 0;
            m.bytecode_mode = .null;
            if (m.location != 0) {
                m.dbg_info = dbg_info;
                m.location_module = module;
            } else if (try entry_values.keptParameter(c, rdi, &local)) |code| {
                m.bytecode = code;
                m.bytecode_space = module.space;
                m.bytecode_mode = .value;
            } else {
                try result.msgs.pushPrint(g.a, .missing_info, expr.range, "Could not find location info for `{s}`.", .{m.redirected});
            }
        },
        .built_in_constants => if (!m.string_mapped) {
            const value: ?u64 = if (std.mem.eql(u8, m.string, "true")) 1 else if (std.mem.eql(u8, m.string, "false")) 0 else null;
            const v = value orelse return;
            m.string_mapped = true;
            var oplist: core.OpList = .{};
            try build.pushUconst(g.a, &oplist, v);
            m.type_key = keys.basic(.bool);
            m.bytecode = try lower.bytecodeFromOplist(g.a, &oplist);
            m.bytecode_mode = .value;
        },
        .built_in_types => if (!m.string_mapped) {
            m.type_key = parse.leafBuiltinTypeKeyFromName(m.string);
            m.string_mapped = !m.type_key.isZero();
        },
        .debug_info_match => if (!m.string_mapped) try debugInfoMatch(g, expr, m),
        .registers => if (!m.string_mapped) {
            const reg_num = c.ir.regs_map.get(m.string);
            if (reg_num == 0) return;
            const arch = c.base.thread_arch;
            const info = rstd.arch.infoFromArch(arch);
            if (reg_num >= info.regCodeCount()) return;
            m.string_mapped = true;
            const code: rstd.arch.RegCode = @intCast(reg_num);
            const rng = info.ranges[code];
            var oplist: core.OpList = .{};
            try build.pushUconst(g.a, &oplist, rng.min);
            m.bytecode = try lower.bytecodeFromOplist(g.a, &oplist);
            m.bytecode_mode = .offset;
            m.bytecode_space = c.base.thread_reg_space;
            const is_vector = info.is_vector[code];
            m.type_key = if (is_vector) keys.reg(arch, code) else switch (rng.len()) {
                1 => keys.basic(.u8),
                2 => keys.basic(.u16),
                4 => keys.basic(.u32),
                8 => keys.basic(.u64),
                else => keys.reg(arch, code),
            };
        },
        .macros => if (!m.generated) {
            const map = c.ir.macro_map orelse return;
            const macro_expr = map.lookup(m.string);
            if (macro_expr.isNil()) return;
            m.generated = true;
            map.incPoison(m.string);
            defer map.decPoison(m.string);
            result.* = try g.subDefault(macro_expr);
        },
    }
}

/// The debug information path: the qualifier's module, debug information
/// or unit, the disambiguator's index, then the match as a variable,
/// procedure or type.
fn debugInfoMatch(g: *gen.Gen, expr: *Expr, m: *Mapped) Error!void {
    const c = g.c;
    const qualifier = expr.qualifier;
    var qualifier_module_num: u64 = 0;
    var qualifier_dbg_info_num: u64 = 0;
    var leftover: []const u8 = "";
    var piece_start: usize = 0;
    var off: usize = 0;
    while (off <= qualifier.len) : (off += 1) {
        if (off != qualifier.len and qualifier[off] != ':' and qualifier[off] != '!') continue;
        const piece = qualifier[piece_start..off];
        var was_module = false;
        if (qualifier_module_num == 0) {
            qualifier_module_num = c.base.module_from_name_map.get(piece);
            was_module = qualifier_module_num != 0;
        }
        var was_dbg_info = false;
        if (qualifier_dbg_info_num == 0) {
            qualifier_dbg_info_num = c.base.dbg_info_from_name_map.get(piece);
            was_dbg_info = qualifier_dbg_info_num != 0;
        }
        if (!was_module and !was_dbg_info) leftover = piece;
        piece_start = off + 1;
    }

    var allow_other = true;
    var target = c.base.primary_dbg_info;
    if (1 <= qualifier_dbg_info_num and qualifier_dbg_info_num <= c.base.dbg_infos.len) {
        target = &c.base.dbg_infos[@intCast(qualifier_dbg_info_num - 1)];
        allow_other = false;
    } else if (1 <= qualifier_module_num and qualifier_module_num <= c.base.modules.len) {
        target = c.dbgInfoFromModule(&c.base.modules[@intCast(qualifier_module_num - 1)]);
        allow_other = false;
    }

    var unit_idx: u32 = 0;
    if (leftover.len != 0 and target != &Ctx.dbg_info_nil) {
        const p = target.rdi;
        const map = p.nameMap(p.element(.name_maps, @backingInt(rstd.rdi.format.NameMapKind.units)));
        const matches = p.matchesFromMapNode(p.nameMapLookup(map, leftover));
        if (matches.len != 0) {
            unit_idx = matches.get(0);
            allow_other = false;
        }
    }

    var disambiguating_idx: u64 = 0;
    if (expr.disambiguator.len != 0) disambiguating_idx = strings.u64FromCRules(expr.disambiguator) orelse 0;
    const idx32: u32 = @truncate(disambiguating_idx);
    var flags: match_.Flags = match_.Flag.all_symbols;
    if (allow_other) flags |= match_.Flag.allow_other_debug_infos;
    var match = c.matchName(m.string, idx32, unit_idx, flags, target);
    const match_rdi = if (c.rdiFromNum(match.dbg_info_num)) |r| r else &core.rdi_nil;

    // an ambiguous variable of the primary debug information: tried as a
    // name inside the procedure at the thread's address
    if ((match.section_kind == .global_variables or match.section_kind == .thread_variables) and match.count != 1 and match_rdi == c.base.primary_dbg_info.rdi) {
        const voff = c.base.thread_ip_voff;
        const rdi = match_rdi;
        const voff_unit: u32 = @truncate(rdi.unitIdxFromVoff(voff));
        var name = m.string;
        const symbol = symbolFromSection(rdi, match.section_kind, match.idx);
        if (symbol.container_idx != 0) {
            const procedure = rdi.procedureFromVoff(voff);
            const procedure_name = try rstd.rdi.local.fullyQualifiedSymbol(g.a, rdi, procedure);
            name = try g.a.print("{s}.{s}", .{ procedure_name, m.string });
        }
        const qualified = c.matchName(name, idx32, voff_unit, match_.Flag.all_symbols, c.base.primary_dbg_info);
        if (qualified.idx != 0) match = qualified;
    }
    // not the reference's: a variable before a constant of another unit,
    // such as those of the Zig runtime every program of `zig cc` has
    if (match.section_kind == .constants and !unitHasConstant(match_rdi, c.base.thread_ip_voff, match.idx)) {
        const variable = c.matchName(m.string, idx32, unit_idx, match_.Flag.global_vars | match_.Flag.thread_vars | (flags & match_.Flag.allow_other_debug_infos), target);
        if (variable.idx != 0) match = variable;
    }
    const rdi = if (c.rdiFromNum(match.dbg_info_num)) |r| r else &core.rdi_nil;

    var dbg_info: *const core.DbgInfo = &Ctx.dbg_info_nil;
    var dbg_info_num: u32 = 0;
    for (c.base.dbg_infos, 0..) |*d, i| {
        if (d.rdi == rdi) {
            dbg_info = d;
            dbg_info_num = @intCast(i + 1);
            break;
        }
    }
    var module: *const core.Module = &Ctx.module_nil;
    for (c.base.modules) |*mod| {
        if (mod.dbg_info_num != dbg_info_num) continue;
        module = mod;
        if (mod == c.base.primary_module or mod.space.eql(c.base.primary_module.space)) break;
    }

    if (match.idx == 0 or dbg_info == &Ctx.dbg_info_nil) return;
    switch (match.section_kind) {
        .global_variables, .thread_variables, .constants => {
            const symbol = symbolFromSection(rdi, match.section_kind, match.idx);
            const node = rdi.element(.type_nodes, symbol.type_idx);
            m.string_mapped = true;
            m.type_key = keys.ext(keys.kindFromRdi(node.kind), symbol.type_idx, dbg_info_num);
            m.location = rdi.locationFromLocationVoff(symbol.location, c.base.thread_ip_voff);
            m.dbg_info = dbg_info;
            m.location_module = module;
            m.bytecode_mode = .offset;
        },
        .procedures => {
            const procedure = rdi.element(.procedures, match.idx);
            const node = rdi.element(.type_nodes, procedure.type_idx);
            m.type_key = keys.ext(keys.kindFromRdi(node.kind), procedure.type_idx, dbg_info_num);
            m.location = loc_.fromVoff(rdi.firstVoffFromProcedure(procedure));
            m.dbg_info = dbg_info;
            m.location_module = module;
            m.bytecode_mode = .value;
        },
        .type_nodes => {
            const node = rdi.element(.type_nodes, match.idx);
            m.type_key = keys.ext(keys.kindFromRdi(node.kind), match.idx, dbg_info_num);
            m.dbg_info = dbg_info;
            m.string_mapped = true;
        },
        else => {},
    }
}

fn symbolFromSection(rdi: *const rstd.rdi.Parsed, kind: rstd.rdi.SectionKind, idx: u32) rstd.rdi.format.Symbol {
    return switch (kind) {
        .global_variables => rdi.element(.global_variables, idx),
        .thread_variables => rdi.element(.thread_variables, idx),
        .constants => rdi.element(.constants, idx),
        else => rdi.element(.procedures, idx),
    };
}

/// Whether the unit at `voff` has the constant of index `idx`.
fn unitHasConstant(rdi: *const rstd.rdi.Parsed, voff: u64, idx: u32) bool {
    const unit = rdi.element(.units, @as(u32, @truncate(rdi.unitIdxFromVoff(voff))));
    return unit.constants_first_idx <= idx and idx - unit.constants_first_idx < unit.constants_count;
}
