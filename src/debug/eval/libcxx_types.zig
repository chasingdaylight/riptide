//! How the types of LLVM's C++ library, libc++, show (#875): the one that
//! `zig c++` builds with. Its names are in the namespace `std::__1`, and what
//! a view reads is looked at first, so that a layout of another version shows
//! its members as they are. Not the reference's, whose views are MSVC's.

const std = @import("std");
const core = @import("core.zig");
const cache = @import("types/cache.zig");
const ops = @import("types/ops.zig");
const template_name = @import("template_name.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");

const namespace = "std::__1::";

const Container = enum {
    vector,
    basic_string,
    basic_string_view,
    unique_ptr,
    shared_ptr,
    weak_ptr,
    optional,
    array,
    span,
    list,
    map,
    multimap,
    set,
    multiset,
    unordered_map,
    unordered_multimap,
    unordered_set,
    unordered_multiset,
};

/// The hook expression of a container of libc++'s, or null for any other type.
pub fn hookFromType(c: *Ctx, a: Allocator, key: core.TypeKey) core.Error!?[]const u8 {
    const t = try cache.typeFromKey(c, key);
    if (t.kind != .@"struct" and t.kind != .class) return null;
    if (!std.mem.startsWith(u8, t.name, namespace)) return null;
    const name = template_name.split(t.name[namespace.len..]) orelse return null;
    switch (std.meta.stringToEnum(Container, name.base) orelse return null) {
        .vector => return try with(c, key, &.{ "__begin_", "__end_" }, "array($.__begin_, $.__end_ - $.__begin_)"),
        .basic_string => return stringExpr(c, key),
        .basic_string_view => return try with(c, key, &.{ "__data_", "__size_" }, "array($.__data_, $.__size_)"),
        .unique_ptr, .shared_ptr, .weak_ptr => return try with(c, key, &.{"__ptr_"}, "$.__ptr_"),
        .optional => return try with(c, key, &.{ "__engaged_", "__val_" }, "$.__engaged_ ? $.__val_ : \"nullopt\""),
        .array => return try with(c, key, &.{"__elems_"}, "$.__elems_"),
        .span => {
            if (try with(c, key, &.{ "__data_", "__size_" }, "array($.__data_, $.__size_)")) |e| return e;
            // of an extent that its type says
            const extent = template_name.number(name.arg(1) orelse return null) orelse return null;
            return try with(c, key, &.{"__data_"}, try a.print("array($.__data_, {d})", .{extent}));
        },
        .list => return try with(c, key, &.{ "__end_", "__size_" }, try a.print(
            "links(cast(`{s}__list_node<{s}{s}void *>` *)$.__end_.__next_, __next_, __value_, $.__size_)",
            .{ namespace, name.arg(0) orelse return null, name.separator() },
        )),
        .map, .multimap, .set, .multiset => {
            const tree = try inner(c, key, "__tree_", "__tree") orelse return null;
            return try a.print(
                "tree(cast(`{s}__tree_node<{s}{s}void *>` *)$.__tree_.__end_node_.__left_, __left_, __right_, __value_, $.__tree_.__size_)",
                .{ namespace, tree.arg(0) orelse return null, tree.separator() },
            );
        },
        .unordered_map, .unordered_multimap, .unordered_set, .unordered_multiset => {
            const table = try inner(c, key, "__table_", "__hash_table") orelse return null;
            return try a.print(
                "links(cast(`{s}__hash_node<{s}{s}void *>` *)$.__table_.__first_node_.__next_, __next_, __value_, $.__table_.__size_)",
                .{ namespace, table.arg(0) orelse return null, table.separator() },
            );
        },
    }
}

/// `expr` where `key` has each of `members`.
fn with(c: *Ctx, key: core.TypeKey, members: []const []const u8, expr: []const u8) core.Error!?[]const u8 {
    for (members) |m| if ((try cache.memberFromName(c, key, m)).kind != .data_field) return null;
    return expr;
}

/// The name of the type of `key`'s member `member`, where it is of the
/// template `base` of libc++'s.
fn inner(c: *Ctx, key: core.TypeKey, member: []const u8, base: []const u8) core.Error!?template_name.Name {
    const m = try cache.memberFromName(c, key, member);
    if (m.kind != .data_field) return null;
    const t = try cache.typeFromKey(c, try ops.unwrap(c, m.type_key, ops.Unwrap.all_decorative));
    if (!std.mem.startsWith(u8, t.name, namespace)) return null;
    const name = template_name.split(t.name[namespace.len..]) orelse return null;
    return if (std.mem.eql(u8, name.base, base)) name else null;
}

/// A string: in itself while it is short, which the first byte's lowest bit
/// says, else elsewhere. The other layout, Apple's, has the bit at the end.
fn stringExpr(c: *Ctx, key: core.TypeKey) core.Error!?[]const u8 {
    const rep = try cache.memberFromName(c, key, "__rep_");
    if (rep.kind != .data_field or rep.off != 0) return null;
    const long = try cache.memberFromName(c, try ops.unwrap(c, rep.type_key, ops.Unwrap.all_decorative), "__l");
    if (long.kind != .data_field) return null;
    const data = try cache.memberFromName(c, try ops.unwrap(c, long.type_key, ops.Unwrap.all_decorative), "__data_");
    if (data.kind != .data_field or data.off == 0) return null;
    return "$.__rep_.__s.__is_long_ ? array($.__rep_.__l.__data_, $.__rep_.__l.__size_) : $.__rep_.__s.__data_";
}
