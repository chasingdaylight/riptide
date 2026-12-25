//! A type's data members, its base classes' included, sorted by offset,
//! with the gaps between them as padding members. Ported from the RAD
//! Debugger's `eval/eval_types.c` (`e_type_data_members_from_key`) at
//! d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const core = @import("../core.zig");
const keys = @import("keys.zig");
const cache = @import("cache.zig");
const Ctx = @import("../Ctx.zig");

const Allocator = std.mem.Allocator;
const TypeKey = core.TypeKey;
const Member = core.Member;

/// `e_type_qsort_compare_members_offset`: by kind, then by offset.
fn lessByOffset(_: void, a: Member, b: Member) bool {
    if (a.kind != b.kind) return @backingInt(a.kind) < @backingInt(b.kind);
    return a.off < b.off;
}

const Task = struct {
    base_off: u64,
    chain: []const TypeKey,
    type: *const core.Type,
};

/// `e_type_data_members_from_key`: the named data members of `key` and
/// of its bases, made in `a`.
pub fn dataMembersFromKey(c: *Ctx, a: Allocator, key: TypeKey) core.Error![]const Member {
    const root_kind = keys.kindFromKey(key);
    var list: std.ArrayList(Member) = .empty;
    var need_sort = false;
    var tasks: std.ArrayList(Task) = .empty;
    try tasks.append(a, .{ .base_off = 0, .chain = &.{}, .type = try cache.typeFromKey(c, key) });
    var ti: usize = 0;
    while (ti < tasks.items.len) : (ti += 1) {
        const task = tasks.items[ti];
        const members = task.type.members orelse continue;
        var last_off: u64 = 0;
        for (members[0..@min(members.len, task.type.count)]) |m| {
            if (m.name.len != 0 and m.kind == .data_field) {
                var n = m;
                n.off += task.base_off;
                n.inheritance_key_chain = task.chain;
                try list.append(a, n);
                need_sort = need_sort or n.off < last_off;
                last_off = n.off;
            } else if (m.kind == .base) {
                const chain = try a.alloc(TypeKey, task.chain.len + 1);
                @memcpy(chain[0..task.chain.len], task.chain);
                chain[task.chain.len] = m.type_key;
                try tasks.append(a, .{ .base_off = m.off + task.base_off, .chain = chain, .type = try cache.typeFromKey(c, m.type_key) });
                need_sort = true;
            }
        }
    }
    const struct_like = (root_kind == .@"struct" or root_kind == .class) and key.kind != .cons;
    if (need_sort and struct_like) std.mem.sort(Member, list.items, {}, lessByOffset);
    if (!struct_like) return list.items;

    // the gaps between members, as `$padding_N` byte arrays
    var out: std.ArrayList(Member) = .empty;
    var padding_idx: u64 = 0;
    for (list.items, 0..) |m, i| {
        try out.append(a, m);
        if (i + 1 >= list.items.len) continue;
        const end = m.off + keys.byteSizeFromKey(c, m.type_key);
        const next = list.items[i + 1].off;
        if (next > end) {
            try out.append(a, .{
                .kind = .padding,
                .type_key = try keys.consArray(c, keys.basic(.u8), next - end, core.TypeFlag.is_not_text),
                .off = end,
                .name = try a.print("$padding_{d}", .{padding_idx}),
            });
            padding_idx += 1;
        }
    }
    return out.items;
}
