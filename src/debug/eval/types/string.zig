//! A type key written as C writes types (`int *`, `char (*)[4]`,
//! `struct point`). Ported from the RAD Debugger's `eval/eval_types.c`
//! ("key -> string") at d33d0a49 (MIT; Epic Games Tools).
// cspell:ignore lref rref

const std = @import("std");
const core = @import("../core.zig");
const keys = @import("keys.zig");
const ops = @import("ops.zig");
const cache = @import("cache.zig");
const expr_ = @import("../expr.zig");
const Ctx = @import("../Ctx.zig");

const Allocator = std.mem.Allocator;
const TypeKey = core.TypeKey;
const Error = core.Error;
const Out = std.ArrayList(u8);

const whitespace = " \t\r\n\x0b\x0c";

/// `e_type_lhs_string_from_key`: what comes before a declarator's name.
pub fn lhs(c: *Ctx, a: Allocator, key: TypeKey, out: *Out, prec: u32, skip_return: bool) Error!void {
    const kind = keys.kindFromKey(key);
    switch (kind) {
        .null => {},
        .bitfield => {
            const t = try cache.typeFromKey(c, key);
            try lhs(c, a, t.direct_type_key, out, prec, skip_return);
            try out.print(a, ": {d}", .{t.count});
        },
        .modifier => {
            const t = try cache.typeFromKey(c, key);
            try lhs(c, a, t.direct_type_key, out, 1, skip_return);
            if (t.flags & core.TypeFlag.@"const" != 0) try out.appendSlice(a, "const ");
            if (t.flags & core.TypeFlag.@"volatile" != 0) try out.appendSlice(a, "volatile ");
            if (t.flags & core.TypeFlag.restrict != 0) try out.appendSlice(a, "restrict ");
        },
        .variadic => try out.appendSlice(a, "..."),
        .incomplete_struct, .incomplete_union, .incomplete_enum, .incomplete_class => {
            const keyword = switch (kind) {
                .incomplete_struct => "struct",
                .incomplete_union => "union",
                .incomplete_enum => "enum",
                else => "class",
            };
            try out.print(a, "{s} {s} ", .{ keyword, (try cache.typeFromKey(c, key)).name });
        },
        .array => {
            try lhs(c, a, try ops.direct(c, key), out, 2, skip_return);
            if (prec == 1) try out.append(a, '(');
        },
        .function => {
            if (!skip_return) try lhs(c, a, try ops.direct(c, key), out, 2, false);
            if (prec == 1) try out.append(a, '(');
        },
        .lens => {
            const t = try cache.typeFromKey(c, key);
            try out.print(a, "{s}(", .{t.name});
            try out.appendSlice(a, try fromKey(c, a, try ops.direct(c, key)));
            for (t.args orelse &.{}) |arg| try out.print(a, ", {s}", .{try expr_.toString(c, a, arg, "")});
            try out.append(a, ')');
        },
        .ptr => {
            try lhs(c, a, try ops.direct(c, key), out, 1, skip_return);
            try out.append(a, '*');
            const t = try cache.typeFromKey(c, key);
            if (t.count != 1) try out.print(a, ".{d}", .{t.count});
        },
        .lref => {
            try lhs(c, a, try ops.direct(c, key), out, 1, skip_return);
            try out.append(a, '&');
        },
        .rref => {
            try lhs(c, a, try ops.direct(c, key), out, 1, skip_return);
            try out.appendSlice(a, "&&");
        },
        .member_ptr => {
            const t = try cache.typeFromKey(c, key);
            try lhs(c, a, t.direct_type_key, out, 1, skip_return);
            const container = try cache.typeFromKey(c, t.owner_type_key);
            try out.appendSlice(a, if (container.kind != .null) container.name else "<unknown-class>");
            try out.appendSlice(a, "::*");
        },
        .meta_expr, .meta_display_name, .meta_description => try lhs(c, a, try ops.direct(c, key), out, prec, skip_return),
        // the named kinds (struct, union, enum, class, alias) and the rest
        else => try out.print(a, "{s} ", .{(try cache.typeFromKey(c, key)).name}),
    }
}

/// `e_type_rhs_string_from_key`: what comes after a declarator's name.
pub fn rhs(c: *Ctx, a: Allocator, key: TypeKey, out: *Out, prec: u32) Error!void {
    switch (keys.kindFromKey(key)) {
        .bitfield, .meta_expr => try rhs(c, a, try ops.direct(c, key), out, prec),
        .modifier, .ptr, .lref, .rref, .member_ptr => try rhs(c, a, try ops.direct(c, key), out, 1),
        .array => {
            const t = try cache.typeFromKey(c, key);
            if (prec == 1) try out.append(a, ')');
            try out.print(a, "[{d}]", .{t.count});
            try rhs(c, a, try ops.direct(c, key), out, 2);
        },
        .function => {
            const t = try cache.typeFromKey(c, key);
            if (prec == 1) try out.append(a, ')');
            if (t.count == 0) {
                try out.appendSlice(a, "(void)");
            } else {
                try out.append(a, '(');
                const params = t.param_type_keys orelse &.{};
                for (0..@intCast(t.count)) |i| {
                    const pk = if (i < params.len) params[i] else TypeKey.zero;
                    try out.appendSlice(a, try fromKey(c, a, pk));
                    if (i + 1 < t.count) try out.appendSlice(a, ", ");
                }
                try out.append(a, ')');
            }
            try rhs(c, a, try ops.direct(c, key), out, 2);
        },
        else => {},
    }
}

/// `e_type_string_from_key`, without the whitespace at its ends.
pub fn fromKey(c: *Ctx, a: Allocator, key: TypeKey) Error![]const u8 {
    var out: Out = .empty;
    try lhs(c, a, key, &out, 0, false);
    try rhs(c, a, key, &out, 0);
    return std.mem.trim(u8, out.items, whitespace);
}
