//! How the types of GCC's C++ library, libstdc++, show (#875), as the
//! headers of GCC 16.2 lay them out. The members a view reads are looked at
//! first, so that another version's layout shows as it is. A node keeps its
//! value as bytes, so the value's type comes from the container's name.
//! Not the reference's, whose views are MSVC's.
// cspell:ignore cxx11 libstdc

const std = @import("std");
const core = @import("core.zig");
const cache = @import("types/cache.zig");
const keys = @import("types/keys.zig");
const match = @import("match.zig");
const ops = @import("types/ops.zig");
const parse = @import("parse.zig");
const template_name = @import("template_name.zig");

const Allocator = std.mem.Allocator;
const Ctx = @import("Ctx.zig");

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

/// The hook expression of a container of libstdc++'s, or null for any other
/// type.
pub fn hookFromType(c: *Ctx, a: Allocator, key: core.TypeKey) core.Error!?[]const u8 {
    const t = try cache.typeFromKey(c, key);
    if (t.kind != .@"struct" and t.kind != .class) return null;
    if (!std.mem.startsWith(u8, t.name, "std::")) return null;
    var rest = t.name["std::".len..];
    // the namespace of the strings and lists since GCC 5
    if (std.mem.startsWith(u8, rest, "__cxx11::")) rest = rest["__cxx11::".len..];
    const name = template_name.split(rest) orelse return null;
    switch (std.meta.stringToEnum(Container, name.base) orelse return null) {
        // one of `bool` keeps bits, which no array shows
        .vector => return if (std.mem.eql(u8, name.arg(0) orelse "", "bool")) null else try with(c, key, &.{ "_M_impl", "_M_start" }, "array($._M_impl._M_start, $._M_impl._M_finish - $._M_impl._M_start)"),
        .basic_string => {
            if (!try has(c, key, &.{"_M_string_length"})) return null;
            return try with(c, key, &.{ "_M_dataplus", "_M_p" }, "array($._M_dataplus._M_p, $._M_string_length)");
        },
        .basic_string_view => {
            if (!try has(c, key, &.{"_M_len"})) return null;
            return try with(c, key, &.{"_M_str"}, "array($._M_str, $._M_len)");
        },
        .unique_ptr => {
            // the pointer alone, where its deleter has nothing to keep
            const size = keys.byteSizeFromKey(c, try keys.consPtr(c, c.base.primary_module.arch, keys.basic(.void), 1, 0));
            if (!try has(c, key, &.{"_M_t"}) or t.byte_size != size) return null;
            const element = try typeText(c, a, name.arg(0) orelse return null) orelse return null;
            return try a.print("cast({s} *)(*(cast(uint{d} *)(&$)))", .{ element, size * 8 });
        },
        .shared_ptr, .weak_ptr => {
            if (!try has(c, key, &.{"_M_refcount"})) return null;
            return try with(c, key, &.{"_M_ptr"}, "$._M_ptr");
        },
        .optional => {
            if (!try has(c, key, &.{ "_M_payload", "_M_engaged" })) return null;
            return try with(c, key, &.{ "_M_payload", "_M_payload", "_M_value" }, "$._M_payload._M_engaged ? $._M_payload._M_payload._M_value : \"nullopt\"");
        },
        .array => return try with(c, key, &.{"_M_elems"}, "$._M_elems"),
        .span => {
            if (try with(c, key, &.{ "_M_extent", "_M_extent_value" }, "array($._M_ptr, $._M_extent._M_extent_value)")) |e| return e;
            // of an extent that its type says
            const extent = template_name.number(name.arg(1) orelse return null) orelse return null;
            return try with(c, key, &.{"_M_ptr"}, try a.print("array($._M_ptr, {d})", .{extent}));
        },
        .list => {
            const value = name.arg(0) orelse return null;
            const node = try a.print("std::_List_node<{s}>", .{try closed(a, value)});
            const element = try typeText(c, a, value) orelse return null;
            if (!isType(c, node)) return null;
            return try with(c, key, &.{ "_M_impl", "_M_node", "_M_size" }, try a.print(
                "links(cast(`{s}` *)$._M_impl._M_node._M_next, _M_next, cast({s})_M_storage, $._M_impl._M_node._M_size)",
                .{ node, element },
            ));
        },
        .map, .multimap, .set, .multiset => {
            const value = try innerArg(c, key, "_M_t", "std::_Rb_tree", 1) orelse return null;
            const node = try a.print("std::_Rb_tree_node<{s}>", .{try closed(a, value)});
            const element = try typeText(c, a, value) orelse return null;
            if (!isType(c, node)) return null;
            return try with(c, key, &.{ "_M_t", "_M_impl", "_M_header", "_M_parent" }, try a.print(
                "tree(cast(`{s}` *)$._M_t._M_impl._M_header._M_parent, _M_left, _M_right, cast({s})_M_storage, $._M_t._M_impl._M_node_count)",
                .{ node, element },
            ));
        },
        .unordered_map, .unordered_multimap, .unordered_set, .unordered_multiset => {
            const value = try innerArg(c, key, "_M_h", "std::_Hashtable", 1) orelse return null;
            const element = try typeText(c, a, value) orelse return null;
            // a node that keeps its hash is another type
            const node = for ([_][]const u8{ "false", "true", "0", "1" }) |kept| {
                const n = try a.print("std::__detail::_Hash_node<{s}{s}{s}>", .{ value, template_name.separatorOf(t.name), kept });
                if (isType(c, n)) break n;
            } else return null;
            return try with(c, key, &.{ "_M_h", "_M_before_begin", "_M_nxt" }, try a.print(
                "links(cast(`{s}` *)$._M_h._M_before_begin._M_nxt, _M_nxt, cast({s})_M_storage, $._M_h._M_element_count)",
                .{ node, element },
            ));
        },
    }
}

/// Whether `key` has the member `path[0]`, its type the member `path[1]`, ...
fn has(c: *Ctx, key: core.TypeKey, path: []const []const u8) core.Error!bool {
    var at = key;
    for (path) |name| {
        const m = try cache.memberFromName(c, at, name);
        if (m.kind != .data_field) return false;
        at = try ops.unwrap(c, m.type_key, ops.Unwrap.all_decorative);
    }
    return true;
}

/// `expr` where `key` has the members of `path`.
fn with(c: *Ctx, key: core.TypeKey, path: []const []const u8, expr: []const u8) core.Error!?[]const u8 {
    return if (try has(c, key, path)) expr else null;
}

/// Argument `i` of the template `base` that `key`'s member `member` is of.
fn innerArg(c: *Ctx, key: core.TypeKey, member: []const u8, base: []const u8, i: usize) core.Error!?[]const u8 {
    const m = try cache.memberFromName(c, key, member);
    if (m.kind != .data_field) return null;
    const t = try cache.typeFromKey(c, try ops.unwrap(c, m.type_key, ops.Unwrap.all_decorative));
    const name = template_name.split(t.name) orelse return null;
    return if (std.mem.eql(u8, name.base, base)) name.arg(i) else null;
}

/// `arg` as a template's last argument: with a blank before the `>` of a
/// template.
fn closed(a: Allocator, arg: []const u8) Allocator.Error![]const u8 {
    return if (std.mem.endsWith(u8, arg, ">")) try a.print("{s} ", .{arg}) else arg;
}

fn isType(c: *Ctx, name: []const u8) bool {
    return c.matchName(name, 0, 0, match.Flag.types | match.Flag.allow_other_debug_infos, c.base.primary_dbg_info).section_kind == .type_nodes;
}

/// C++'s names of the numbers, which the debug information has in another
/// order of words, and Windows's sizes of them.
const numbers = std.StaticStringMap([]const u8).initComptime(.{
    .{ "signed char", "int8" },
    .{ "unsigned char", "uint8" },
    .{ "short", "int16" },
    .{ "unsigned short", "uint16" },
    .{ "wchar_t", "char16" },
    .{ "char16_t", "char16" },
    .{ "char32_t", "char32" },
    .{ "int", "int32" },
    .{ "unsigned int", "uint32" },
    .{ "long", "int32" },
    .{ "unsigned long", "uint32" },
    .{ "long long", "int64" },
    .{ "unsigned long long", "uint64" },
});

/// The type that a template's argument names, as an expression has it; null
/// where it is not known.
fn typeText(c: *Ctx, a: Allocator, arg: []const u8) core.Error!?[]const u8 {
    const base = std.mem.trimEnd(u8, arg, "* ");
    const stars = arg[base.len..];
    if (numbers.get(base)) |n| return try a.print("{s}{s}", .{ n, stars });
    if (!parse.leafBuiltinTypeKeyFromName(base).isZero()) return arg;
    return if (isType(c, base)) try a.print("`{s}`{s}", .{ base, stars }) else null;
}

test "eval: a template's last argument" {
    const text = try closed(std.testing.allocator, "std::pair<int const, int>");
    defer std.testing.allocator.free(text);
    try std.testing.expectEqualStrings("std::pair<int const, int> ", text);
}
