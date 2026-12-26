//! The value string of a pointer, function or array: the address, the
//! string or symbol it points at, and with read-only display rules what
//! it points at (`0x1000 -> {1, 2}`). Ported from the RAD Debugger's
//! `eval_visualization/eval_visualization_core.c` (the pointer case of
//! `ev_string_iter_next`) at d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const rstd = @import("rstd");
const core = @import("../core.zig");
const keys = @import("../types/keys.zig");
const kinds = @import("../types/kinds.zig");
const ops = @import("../types/ops.zig");
const cache = @import("../types/cache.zig");
const type_string = @import("../types/string.zig");
const bundles = @import("../bundles.zig");
const strings = @import("../strings.zig");
const viz = @import("core.zig");
const leaf = @import("leaf.zig");
const string_iter = @import("string_iter.zig");

const unknown_bytes = @import("../unknown_bytes.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("../Ctx.zig");
const Error = core.Error;
const Eval = core.Eval;
const StringFlag = viz.StringFlag;
const Task = string_iter.Task;
const Step = string_iter.Step;
const TypeKind = core.TypeKind;

/// What the caller does next: nothing, or write the value as an
/// expansion in brackets.
pub const Next = enum { done, brackets };

/// `EV_StringPtrData`.
const PtrData = struct {
    value_eval: Eval,
    type: *const core.Type,
    direct_type: *const core.Type,
    ptee_has_content: bool = false,
    ptee_has_string: bool = false,
    did_prefix_content: bool = false,
    did_prefix_string: bool = false,
    did_redirect: bool = false,
    did_pre_prefix_ptr: bool = false,
    addr_is_good: bool = false,
};

/// `EV_STRING_ITER_STRING_BUFFER_CAPACITY`.
const string_buffer_capacity = 4096;

/// One step of a pointer, function or array task.
pub fn step(c: *Ctx, a: Allocator, task: *Task, kind: TypeKind, s: *Step) Error!Next {
    const params = &task.params;
    const eval = task.eval;
    const type_key = eval.irtree.type_key;
    const t = try cache.typeFromKey(c, type_key);
    if (t.flags & core.TypeFlag.array_like_expansion != 0) return .brackets;
    if (kind == .array and task.redirect_to_sets_and_structs) return .brackets;
    // its elements one by one, those not known among them
    if (kind == .array and eval.irtree.mode == .value and eval.unknown & unknown_bytes.low(t.byte_size) != 0) return .brackets;

    const data: *PtrData = if (task.user_data) |p| @ptrCast(@alignCast(p)) else try newData(c, a, task);
    if (data.did_redirect) return .done;
    const v = data.value_eval.value.int;
    switch (task.idx) {
        // the address first, where asked for
        0 => {
            if (params.flags & StringFlag.disable_addresses == 0 and params.flags & StringFlag.addresses_before_content != 0) {
                var str = try leaf.stringFromU64(a, v, if (v != 0) 16 else 10, 0);
                if (params.flags & StringFlag.display_address_unmapped_status != 0 and v != 0 and !data.addr_is_good and params.flags & StringFlag.read_only_display_rules != 0) {
                    str = try std.fmt.allocPrint(a, "{s} (unmapped)", .{str});
                }
                s.out = str;
                data.did_pre_prefix_ptr = true;
            }
            s.need_pop = false;
        },
        // the content before the address: a string, or a symbol's name
        1 => {
            const pre_prefix: []const u8 = if (data.did_pre_prefix_ptr) " -> " else "";
            if (t.flags & core.TypeFlag.is_not_text == 0 and !data.did_prefix_content and data.ptee_has_string and
                params.flags & StringFlag.disable_strings == 0 and (kind == .array or params.flags & StringFlag.read_only_display_rules != 0))
            {
                s.out = try std.fmt.allocPrint(a, "{s}{s}", .{ pre_prefix, try stringContent(c, a, task, kind, data) });
                data.did_prefix_content = true;
                data.did_prefix_string = true;
            }
            if (!data.did_prefix_content) {
                const name = try symbolName(c, a, params, type_key, data, pre_prefix);
                if (name.len != 0 or data.did_prefix_content) s.out = name;
            }
            if (kind == .array and !data.did_prefix_content) {
                s.need_pop = false;
                var nt: Task = .{ .params = params.*, .eval = eval };
                nt.redirect_to_sets_and_structs = true;
                s.new_task = nt;
                data.did_redirect = true;
            } else if (kind != .array) {
                s.need_pop = false;
            }
        },
        // the address after the content, or before what it points at
        2 => {
            var str = try leaf.stringFromU64(a, v, if (v != 0) 16 else 10, 0);
            const read_only = params.flags & StringFlag.read_only_display_rules != 0;
            if (params.flags & StringFlag.display_address_unmapped_status != 0 and read_only and v != 0 and !data.addr_is_good) {
                str = try std.fmt.allocPrint(a, "{s} (unmapped)", .{str});
            }
            if (!data.did_pre_prefix_ptr and params.flags & StringFlag.disable_addresses == 0 and read_only and data.did_prefix_content) {
                s.out = try std.fmt.allocPrint(a, " ({s})", .{str});
            } else if (!data.did_pre_prefix_ptr and read_only and !data.did_prefix_content and data.ptee_has_content) {
                if (params.flags & StringFlag.disable_addresses == 0) s.out = try std.fmt.allocPrint(a, "{s} -> ", .{str});
                // a pointer to one: what it points at; to many: nothing yet,
                // as in the reference
                if (data.type.count == 1) {
                    s.need_pop = false;
                    s.new_task = .{ .params = params.*, .eval = try bundles.evalWrap(c, eval, "*$") };
                }
            } else if (!data.did_pre_prefix_ptr and !data.did_prefix_content) {
                s.out = str;
            }
        },
        else => {},
    }
    return .done;
}

/// The task's `EV_StringPtrData`, made at its first step.
fn newData(c: *Ctx, a: Allocator, task: *Task) Error!*PtrData {
    const type_key = task.eval.irtree.type_key;
    const d = try a.create(PtrData);
    d.* = .{
        .value_eval = try bundles.valueEvalFromEval(c, task.eval),
        .type = try cache.typeFromKey(c, type_key),
        .direct_type = try cache.typeFromKey(c, try ops.unwrap(c, type_key, ops.Unwrap.all)),
    };
    const dk = d.direct_type.kind;
    d.ptee_has_content = d.value_eval.value.int != 0 and dk != .null and dk != .void;
    d.ptee_has_string = dk.within(.char8, .uchar32) or dk == .s8 or dk == .u8;
    if (d.value_eval.space.kind == core.SpaceKind.null_kind) {
        d.addr_is_good = true;
    } else {
        var byte: [1]u8 = .{0};
        var bad: [1]u64 = .{0};
        var info: core.SpaceRangeInfo = .{ .byte_bad_flags = &bad };
        const addr = d.value_eval.value.int;
        if (c.spaceRead(d.value_eval.space, &byte, &info, .{ .min = addr, .max = addr +% 1 })) {
            d.addr_is_good = info.flags & core.SpaceRangeFlag.stale != 0 or bad[0] & 1 == 0;
        }
    }
    task.user_data = d;
    return d;
}

/// The string pointed at (or held, by an array value): read up to 4096
/// bytes, halving until a read succeeds; UTF-16 and UTF-32 by element
/// size; limited, then escaped and quoted.
fn stringContent(c: *Ctx, a: Allocator, task: *Task, kind: TypeKind, data: *PtrData) Error![]const u8 {
    const params = &task.params;
    const eval = task.eval;
    const buffer = try a.alloc(u8, string_buffer_capacity);
    @memset(buffer, 0);
    if (kind == .array and eval.irtree.mode == .value) {
        @memcpy(buffer[0..eval.value.bytes.len], &eval.value.bytes);
    } else {
        const addr = data.value_eval.value.int;
        var try_size: u64 = string_buffer_capacity;
        while (try_size >= 16) : (try_size /= 2) {
            if (c.spaceRead(eval.space, buffer[0..@intCast(try_size)], null, .{ .min = addr, .max = addr +% try_size })) break;
        }
        buffer[buffer.len - 1] = 0;
    }
    var string: []const u8 = switch (data.direct_type.byte_size) {
        2 => try utf8FromWide(u16, a, buffer),
        4 => try utf8FromWide(u32, a, buffer),
        else => std.mem.sliceTo(buffer, 0),
    };
    if (params.limit_strings) {
        string = string[0..@min(string.len, params.limit_strings_size)];
    } else if (kind == .array and data.type.count != 0) {
        string = string[0..@min(string.len, data.type.count)];
    }
    if (params.flags & StringFlag.disable_string_quotes == 0 or task.depth > 0) {
        return std.fmt.allocPrint(a, "\"{s}\"", .{try strings.escapedFromRaw(a, string)});
    }
    return string;
}

/// `str8_from_16` of `str16_cstring`, or `str8_from_32` of
/// `str32_cstring`: the units up to the first zero, as UTF-8. Bad units
/// become U+FFFD.
fn utf8FromWide(comptime T: type, a: Allocator, buffer: []const u8) Allocator.Error![]const u8 {
    const n = buffer.len / @sizeOf(T);
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        var cp: u21 = 0xfffd;
        const unit = std.mem.readInt(T, buffer[i * @sizeOf(T) ..][0..@sizeOf(T)], .little);
        if (unit == 0) break;
        if (T == u16) {
            if (std.unicode.utf16IsHighSurrogate(unit) and i + 1 < n) {
                const low = std.mem.readInt(u16, buffer[(i + 1) * 2 ..][0..2], .little);
                if (std.unicode.utf16IsLowSurrogate(low)) {
                    cp = @intCast(0x10000 + ((@as(u32, unit) - 0xd800) << 10) + (low - 0xdc00));
                    i += 1;
                }
            } else if (!std.unicode.utf16IsLowSurrogate(unit)) {
                cp = @intCast(unit);
            }
        } else if (unit <= 0x10ffff and !(unit >= 0xd800 and unit <= 0xdfff)) {
            cp = @intCast(unit);
        }
        var enc: [4]u8 = undefined;
        const len = std.unicode.utf8Encode(cp, &enc) catch 0;
        try out.appendSlice(a, enc[0..len]);
    }
    return out.toOwnedSlice(a);
}

/// The name of the symbol at the address: with read-only display rules
/// the inline site or procedure with its type, else the procedure's
/// name alone; `???` for a function with none. Sets `did_prefix_content`
/// where a name was found.
fn symbolName(c: *Ctx, a: Allocator, params: *const viz.StringParams, type_key: core.TypeKey, data: *PtrData, pre_prefix: []const u8) Error![]const u8 {
    const vaddr = data.value_eval.value.int;
    var module: *const core.Module = &Ctx.module_nil;
    for (c.base.modules) |*m| {
        if (m.vaddr_range.min <= vaddr and vaddr < m.vaddr_range.max) {
            module = m;
            break;
        }
    }
    var dbg_info = c.dbgInfoFromModule(module);
    if (dbg_info == &Ctx.dbg_info_nil) dbg_info = c.dbgInfoFromTypeKey(type_key);
    var dbg_info_num: u32 = 0;
    for (c.base.dbg_infos, 0..) |*d, i| {
        if (d == dbg_info) dbg_info_num = @intCast(i + 1);
    }
    const rdi = dbg_info.rdi;
    const voff = vaddr -% module.vaddr_range.min;
    var out: []const u8 = "";
    var good = false;

    if (params.flags & StringFlag.read_only_display_rules != 0) {
        const scope_idx = rdi.scopeIdxFromVoff(voff);

        // how deep the inline sites around the address go
        var inline_site_count: u64 = 0;
        var s_idx = scope_idx;
        while (s_idx != 0) {
            const sc = rdi.element(.scopes, s_idx);
            if (sc.inline_site_idx == 0) break;
            inline_site_count += 1;
            s_idx = sc.parent_scope_idx;
        }

        if (0 < data.type.depth and data.type.depth <= inline_site_count) {
            // the inline site at the type's depth
            var site: ?rstd.rdi.format.InlineSite = null;
            var depth = inline_site_count;
            s_idx = scope_idx;
            while (s_idx != 0) {
                const sc = rdi.element(.scopes, s_idx);
                if (depth == data.type.depth) {
                    site = rdi.element(.inline_sites, sc.inline_site_idx);
                    break;
                }
                depth -= 1;
                if (depth == 0) break;
                s_idx = sc.parent_scope_idx;
            }
            if (site) |is| {
                const node = rdi.element(.type_nodes, is.type_idx);
                const key = keys.ext(kinds.fromRdi(node.kind), is.type_idx, dbg_info_num);
                const name = rdi.stringFromIdx(is.name_string_idx);
                if (is.type_idx != 0) {
                    out = try typedName(c, a, key, name, pre_prefix, "[inlined] ");
                } else {
                    out = try a.dupe(u8, name);
                }
                good = name.len != 0;
            }
        } else {
            // the procedure of the scope
            const scope = rdi.element(.scopes, scope_idx);
            const procedure = rdi.element(.procedures, scope.proc_idx);
            const node = rdi.element(.type_nodes, procedure.type_idx);
            const key = keys.ext(kinds.fromRdi(node.kind), procedure.type_idx, dbg_info_num);
            const name = try rstd.rdi.local.fullyQualifiedSymbol(a, rdi, procedure);
            if (procedure.type_idx != 0) {
                out = try typedName(c, a, key, name, pre_prefix, "");
            } else if (name.len != 0) {
                out = try std.fmt.allocPrint(a, "{s}{s}", .{ pre_prefix, name });
            }
            good = out.len != 0;
        }
        if (out.len == 0) if (try otherName(a, module, voff, pre_prefix)) |n| {
            out = n;
            good = true;
        };
        if (out.len == 0 and keys.kindFromKey(data.type.direct_type_key) == .function) {
            out = try std.fmt.allocPrint(a, "{s}???", .{pre_prefix});
            good = true;
        }
    } else {
        const scope = rdi.scopeFromVoff(voff);
        const procedure = rdi.procedureFromScope(scope);
        const name = try rstd.rdi.local.fullyQualifiedSymbol(a, rdi, procedure);
        if (name.len != 0) out = try std.fmt.allocPrint(a, "{s}{s}", .{ pre_prefix, name });
        if (out.len == 0) if (try otherName(a, module, voff, pre_prefix)) |n| {
            out = n;
        };
        good = out.len != 0;
    }
    data.did_prefix_content = good;
    return out;
}

/// What `module` has for `voff` where its debug information has no name; not
/// the reference's.
fn otherName(a: Allocator, module: *const core.Module, voff: u64, pre_prefix: []const u8) Error!?[]const u8 {
    const namer = module.namer orelse return null;
    const name = try namer.name(a, voff) orelse return null;
    return try std.fmt.allocPrint(a, "{s}{s}", .{ pre_prefix, name });
}

/// `name` declared with type `key` (`int main(int, char **)`), after
/// `pre_prefix` and `tag`.
fn typedName(c: *Ctx, a: Allocator, key: core.TypeKey, name: []const u8, pre_prefix: []const u8, tag: []const u8) Error![]const u8 {
    var list: std.ArrayList(u8) = .empty;
    try list.appendSlice(a, pre_prefix);
    try list.appendSlice(a, tag);
    try type_string.lhs(c, a, key, &list, 0, false);
    try list.appendSlice(a, name);
    try type_string.rhs(c, a, key, &list, 0);
    return list.toOwnedSlice(a);
}
