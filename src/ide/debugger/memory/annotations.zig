//! What the Memory view marks over the bytes in view: the selected thread's
//! stack, each frame's part of it by its function, the procedures and the
//! globals of the modules, the selected frame's locals, the ranges the
//! debuggee names itself (`raddbg_annotate_vaddr_range`), the members of
//! those that are structures, and the bytes that cannot be read. Ported
//! from "grab annotations for windowed range of memory" of
//! `RD_VIEW_UI_FUNCTION_DEF(memory)` (`src/raddbg/raddbg_views.c`), commit
//! d33d0a49 of EpicGames/raddebugger; MIT, Copyright (c) Epic Games Tools.

const std = @import("std");
const rstd = @import("rstd");
const debug = @import("../../../debug/__root__.zig");
const eval = @import("../../../debug/eval/__root__.zig");
const frames = @import("../frames.zig");

const Allocator = std.mem.Allocator;
const Range = eval.core.Range;
const keys = eval.types.keys;
const rdi = rstd.rdi;

/// A mark over a range of bytes.
pub const Annotation = struct {
    name: []const u8,
    /// The theme's color of its text, and of its background darkened by
    /// `shade` fifths (none where null).
    color: []const u8,
    shade: ?u2 = null,
    /// On the view's own background, darkened by twentieths from none, as
    /// the debuggee's own are.
    faint: bool = false,
    /// The theme tag its text is drawn under, if any.
    tag: []const u8 = "",
    range: Range,
    /// A member, written after a dot.
    dot_access: bool = false,
    type_key: eval.core.TypeKey = .{},
};

/// The annotations over each byte in view, the last the innermost.
pub const Marks = struct {
    view: Range,
    list: std.ArrayList(Annotation) = .empty,
    /// For each byte in view, its annotations' indices in `list`.
    of_byte: []std.ArrayList(u32),

    pub fn init(a: Allocator, view: Range) Allocator.Error!Marks {
        const of_byte = try a.alloc(std.ArrayList(u32), @intCast(view.len()));
        @memset(of_byte, .empty);
        return .{ .view = view, .of_byte = of_byte };
    }

    /// Adds `an` over the bytes of its range in view; its index, or null
    /// where none is in view.
    pub fn add(m: *Marks, a: Allocator, an: Annotation) Allocator.Error!?u32 {
        const lo = @max(an.range.min, m.view.min);
        const hi = @min(an.range.max, m.view.max);
        if (lo >= hi) return null;
        const idx: u32 = @intCast(m.list.items.len);
        try m.list.append(a, an);
        var v = lo;
        while (v < hi) : (v += 1) try m.of_byte[@intCast(v - m.view.min)].append(a, idx);
        return idx;
    }

    /// The annotations over the byte at `vaddr`, outermost first.
    pub fn at(m: *const Marks, vaddr: u64) []const u32 {
        if (vaddr < m.view.min or vaddr >= m.view.max) return &.{};
        return m.of_byte[@intCast(vaddr - m.view.min)].items;
    }

    /// The innermost annotation over the byte at `vaddr`.
    pub fn last(m: *const Marks, vaddr: u64) ?*const Annotation {
        const ids = m.at(vaddr);
        return if (ids.len == 0) null else &m.list.items[ids[ids.len - 1]];
    }
};

/// The selected thread's stack: its name, where it begins, and its frames.
pub const Stack = struct { name: []const u8, base: u64, rows: []const frames.Row };

/// The concrete frames' stack pointers, and the function each one's part
/// of the stack belongs to (the frame before's).
fn concrete(a: Allocator, rows: []const frames.Row) Allocator.Error![]const frames.Row {
    var out: std.ArrayList(frames.Row) = .empty;
    for (rows) |r| if (r.inline_depth == 0) try out.append(a, r);
    return out.items;
}

/// The stack and its frames (`fill selected thread stack range annotation`,
/// `fill unwind frame annotations`).
pub fn addStack(m: *Marks, a: Allocator, s: Stack) Allocator.Error!void {
    const cs = try concrete(a, s.rows);
    if (cs.len == 0) return;
    var top = cs[0].regs.rsp;
    _ = try m.add(a, .{ .name = s.name, .color = "text", .range = .{ .min = top, .max = s.base } });
    var procedure = cs[0].place.procedure;
    for (cs[1..]) |f| {
        const range: Range = .{ .min = top, .max = f.regs.rsp };
        top = f.regs.rsp;
        const name = procedure;
        procedure = f.place.procedure;
        if (name.len != 0) _ = try m.add(a, .{ .name = name, .color = "code_symbol", .range = range });
    }
}

fn shadeOf(vaddr: u64) u2 {
    return @intCast(vaddr / 7 % 4);
}

fn moduleAt(c: *const eval.Ctx, vaddr: u64) ?*const eval.core.Module {
    for (c.base.modules) |*mod| if (mod.vaddr_range.min <= vaddr and vaddr < mod.vaddr_range.max) return mod;
    return null;
}

/// The procedures of the process's modules in view (`fill procedures
/// annotations`).
pub fn addProcedures(m: *Marks, a: Allocator, c: *const eval.Ctx) Allocator.Error!void {
    var v = m.view.min;
    while (v < m.view.max) {
        var next = v + 1;
        defer v = next;
        const mod = moduleAt(c, v) orelse continue;
        const p = c.dbgInfoFromModule(mod).rdi;
        const voff = v - mod.vaddr_range.min;
        const proc = rdi.lookup.procedureFromVoff(p, voff);
        if (proc.root_scope_idx == 0) continue;
        const scope = p.element(.scopes, proc.root_scope_idx);
        const lo = rdi.lookup.firstVoffFromScope(p, scope) + mod.vaddr_range.min;
        const hi = rdi.lookup.oplVoffFromScope(p, scope) + mod.vaddr_range.min;
        next = @max(hi, v + 1);
        _ = try m.add(a, .{ .name = p.stringFromIdx(proc.name_string_idx), .color = "code_symbol", .shade = shadeOf(lo), .range = .{ .min = lo, .max = hi } });
    }
}

/// The primary module's globals in view, as variables (`fill globals
/// annotations`).
pub fn addGlobals(m: *Marks, a: Allocator, c: *const eval.Ctx, vars: *std.ArrayList(u32)) Allocator.Error!void {
    const mod = c.base.primary_module;
    if (mod.vaddr_range.max == 0) return;
    const p = c.dbgInfoFromModule(mod).rdi;
    var v = @max(m.view.min, mod.vaddr_range.min);
    while (v < m.view.max and v < mod.vaddr_range.max) {
        var next = v + 1;
        defer v = next;
        const g = rdi.lookup.globalVariableFromVoff(p, v - mod.vaddr_range.min);
        const g_voff = rdi.location.voff(g.location);
        if (g_voff == 0) continue;
        const node = p.element(.type_nodes, g.type_idx);
        const lo = g_voff + mod.vaddr_range.min;
        const hi = lo +| node.byte_size;
        next = @max(hi, v + 1);
        const idx = try m.add(a, .{
            .name = p.stringFromIdx(g.name_string_idx),
            .color = "code_symbol",
            .shade = shadeOf(lo),
            .range = .{ .min = lo, .max = hi },
            .type_key = keys.ext(keys.kindFromRdi(node.kind), g.type_idx, mod.dbg_info_num),
        });
        if (idx) |i| try vars.append(a, i);
    }
}

/// The selected frame's locals in view, as variables (`fill local variable
/// annotations`).
pub fn addLocals(m: *Marks, a: Allocator, c: *eval.Ctx, space: eval.core.Space, vars: *std.ArrayList(u32)) eval.core.Error!void {
    for (c.ir.locals_map.nodes()) |n| {
        const e = try eval.bundles.evalFromString(c, n.string);
        if (e.irtree.mode != .offset or !e.space.eql(space)) continue;
        const size = keys.byteSizeFromKey(c, e.irtree.type_key);
        const lo = e.value.int;
        const idx = try m.add(a, .{ .name = n.string, .color = "code_local", .shade = shadeOf(lo), .range = .{ .min = lo, .max = lo +| size }, .type_key = e.irtree.type_key });
        if (idx) |i| try vars.append(a, i);
    }
}

/// The ranges in view that process `p` names, in the order it named them
/// (`fill debuggee-specified annotations`); the names are copied.
pub fn addDebuggee(m: *Marks, a: Allocator, p: *const debug.engine.entities.Entity) Allocator.Error!void {
    var it = p.first;
    while (it) |e| : (it = e.next) {
        if (e.kind != .address_range_annotation) continue;
        const range: Range = .{ .min = e.vaddr_range.min, .max = e.vaddr_range.max };
        if (range.max <= m.view.min or range.min >= m.view.max) continue;
        _ = try m.add(a, .{ .name = try a.dupe(u8, e.string), .color = "text", .shade = shadeOf(range.min), .faint = true, .range = range });
    }
}

/// The data members of the variables that are structures or classes, and
/// theirs (`for any variable annotations, ... structure members`).
pub fn addMembers(m: *Marks, a: Allocator, c: *eval.Ctx, vars: *std.ArrayList(u32)) eval.core.Error!void {
    var i: usize = 0;
    while (i < vars.items.len) : (i += 1) {
        const parent = m.list.items[vars.items[i]];
        const kind = keys.kindFromKey(parent.type_key);
        if (kind != .@"struct" and kind != .class) continue;
        const t = try eval.types.cache.typeFromKey(c, parent.type_key);
        for (t.members orelse &.{}) |mem| {
            if (mem.kind != .data_field) continue;
            const lo = parent.range.min +| mem.off;
            const range: Range = .{ .min = lo, .max = lo +| keys.byteSizeFromKey(c, mem.type_key) };
            const idx = try m.add(a, .{ .name = mem.name, .color = parent.color, .shade = parent.shade, .range = range, .dot_access = true, .type_key = mem.type_key }) orelse continue;
            const mk = keys.kindFromKey(mem.type_key);
            if (mk == .@"struct" or mk == .class) try vars.append(a, idx);
        }
    }
}

/// The bytes that could not be read, marked as such alone (`fill unmapped
/// annotations`).
pub fn addUnmapped(m: *Marks, a: Allocator, bad: []const u64) Allocator.Error!void {
    var idx: ?u32 = null;
    for (m.of_byte, 0..) |*list, i| {
        if (bad[i / 64] & (@as(u64, 1) << @intCast(i % 64)) == 0) continue;
        const id = idx orelse id: {
            const n: u32 = @intCast(m.list.items.len);
            try m.list.append(a, .{ .name = "(unmapped address)", .color = "text", .tag = "bad", .range = .{} });
            idx = n;
            break :id n;
        };
        list.clearRetainingCapacity();
        try list.append(a, id);
    }
}
