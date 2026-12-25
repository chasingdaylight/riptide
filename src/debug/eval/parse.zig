//! Parsing an expression's tokens into a tree: atoms (identifiers,
//! numbers, characters, strings, parenthesized and `[...]` expressions),
//! prefix operators and casts (`cast(T)x`, `(T)x`, `x as T`), postfix
//! member access, indexing and calls, binary operators by precedence and
//! the ternary, and chains of expressions separated by `,` or `;`. Ported
//! from the RAD Debugger's `eval/eval_parse.c` ("Parsing Functions") at
//! d33d0a49 (MIT; Epic Games Tools).

const std = @import("std");
const core = @import("core.zig");
const token = @import("token.zig");
const expr_ = @import("expr.zig");
const strings = @import("strings.zig");
const keys = @import("types/keys.zig");
const match_ = @import("match.zig");
const Ctx = @import("Ctx.zig");

const Allocator = std.mem.Allocator;
const Expr = core.Expr;
const ExprKind = core.ExprKind;
const Token = core.Token;
const TypeKey = core.TypeKey;
const Parse = core.Parse;
const nil = core.expr_nil;

/// `e_max_precedence`.
pub const max_precedence: i64 = 15;

/// `e_leaf_builtin_type_key_from_name`.
pub fn leafBuiltinTypeKeyFromName(name: []const u8) TypeKey {
    for (builtin_types) |b| {
        if (std.mem.eql(u8, name, b[0])) return keys.basic(b[1]);
    }
    return .zero;
}

const builtin_types = [_]struct { []const u8, core.TypeKind }{
    .{ "uint8", .u8 },      .{ "uint8_t", .u8 },      .{ "uchar", .uchar8 },    .{ "uchar8", .uchar8 },
    .{ "uint16", .u16 },    .{ "uint16_t", .u16 },    .{ "uchar16", .uchar16 }, .{ "uint32", .u32 },
    .{ "uint32_t", .u32 },  .{ "uchar32", .uchar32 }, .{ "uint64", .u64 },      .{ "uint64_t", .u64 },
    .{ "uint128", .u128 },  .{ "uint128_t", .u128 },  .{ "uint256", .u256 },    .{ "uint256_t", .u256 },
    .{ "uint512", .u512 },  .{ "uint512_t", .u512 },  .{ "int8", .s8 },         .{ "int8_t", .s8 },
    .{ "char", .char8 },    .{ "char8", .char8 },     .{ "int16", .s16 },       .{ "int16_t", .s16 },
    .{ "char16", .char16 }, .{ "int32", .s32 },       .{ "int32_t", .s32 },     .{ "char32", .char32 },
    .{ "int64", .s64 },     .{ "int64_t", .s64 },     .{ "int128", .s128 },     .{ "int128_t", .s128 },
    .{ "int256", .s256 },   .{ "int256_t", .s256 },   .{ "int512", .s512 },     .{ "int512_t", .s512 },
    .{ "void", .void },     .{ "bool", .bool },       .{ "float", .f32 },       .{ "float32", .f32 },
    .{ "double", .f64 },    .{ "float64", .f64 },
};

/// `e_leaf_type_key_from_name`. As in the reference, the debug
/// information is searched only where the name is a built-in type's, so
/// a name that is not built in resolves to no type here; the identifier
/// rules of the IR find types by name.
pub fn leafTypeKeyFromName(c: *Ctx, name: []const u8) TypeKey {
    var key = leafBuiltinTypeKeyFromName(name);
    if (!key.isZero()) {
        const m = c.matchName(name, 0, 0, match_.Flag.types | match_.Flag.allow_other_debug_infos, c.base.primary_dbg_info);
        if (m.section_kind == .type_nodes) {
            if (c.rdiFromNum(m.dbg_info_num)) |p| {
                const node = p.element(.type_nodes, m.idx);
                key = keys.ext(keys.kindFromRdi(node.kind), m.idx, m.dbg_info_num);
            }
        }
    }
    return key;
}

/// `e_type_key_from_expr`.
pub fn typeKeyFromExpr(c: *Ctx, e: *Expr) core.Error!TypeKey {
    return switch (e.kind) {
        .leaf_identifier => leafTypeKeyFromName(c, e.string),
        .type_ident => e.type_key,
        .ptr => try keys.consPtr(c, c.base.primary_module.arch, try typeKeyFromExpr(c, e.first), 1, 0),
        .array => try keys.consArray(c, try typeKeyFromExpr(c, e.first), e.value.int, 0),
        else => .zero,
    };
}

/// `e_push_parse_from_string`.
pub fn fromString(c: *Ctx, a: Allocator, text: []const u8) core.Error!Parse {
    const tokens = try token.fromText(a, text);
    return fromTokens(c, a, text, tokens, 0, max_precedence, std.math.maxInt(u64));
}

const PrefixUnary = struct {
    kind: ExprKind,
    range: core.Range,
    cast_type_expr: *Expr = nil,
};

fn isSym(text: []const u8, t: Token, s: []const u8) bool {
    return t.kind == .symbol and std.mem.eql(u8, token.str(text, t), s);
}

fn isIdent(text: []const u8, t: Token, s: []const u8) bool {
    return t.kind == .identifier and std.mem.eql(u8, token.str(text, t), s);
}

/// `e_push_parse_from_string_tokens__prec`: a chain of up to `max_chain`
/// expressions from token `first`, with binary operators of precedence up
/// to `max_prec`; `last_token` is the index after them.
pub fn fromTokens(c: *Ctx, a: Allocator, text: []const u8, tokens: []const Token, first: usize, max_prec: i64, max_chain: u64) core.Error!Parse {
    return parseTokens(c, a, text, tokens, first, max_prec, max_chain, true);
}

/// `fromTokens`, with `qualifiers` false in a ternary's middle part
/// outside brackets, so that `a ? b : c` takes no `b :` qualifier
/// (emanspeaks, #315; the reference takes one there).
fn parseTokens(c: *Ctx, a: Allocator, text: []const u8, tokens: []const Token, first: usize, max_prec: i64, max_chain: u64, qualifiers: bool) core.Error!Parse {
    var it = first;
    const it_opl = tokens.len;
    var result: Parse = .{ .tokens = tokens };
    var chain_count: u64 = 0;
    chain: while (it < it_opl and chain_count < max_chain) {
        // symbols callers may be waiting on
        {
            const t = token.at(tokens, it);
            if (isSym(text, t, ")") or isSym(text, t, "]") or isSym(text, t, ":") or isSym(text, t, "?")) break :chain;
        }
        // commas and semicolons between expressions
        while (it < it_opl) {
            const t = token.at(tokens, it);
            if (isSym(text, t, ",") or isSym(text, t, ";")) it += 1 else break;
        }

        // the atom, and the prefix operators before it
        var prefixes: std.ArrayList(PrefixUnary) = .empty;
        defer prefixes.deinit(a);
        var atom = nil;
        var atom_is_maybe_cast = false;
        var done = false;
        atoms: while (!done and it < it_opl) {
            var got_prefix = false;
            {
                const t = token.at(tokens, it);
                const ts = token.str(text, t);
                var prec: i64 = 0;
                var kind: ExprKind = .nil;
                var cast_expr = nil;
                for (1..ExprKind.count) |k| {
                    const ek: ExprKind = @fromBackingInt(@as(u32, @intCast(k)));
                    const info = ek.opInfo();
                    if (info.kind == .unary_prefix and std.mem.eql(u8, std.mem.trim(u8, info.pre, " \t\r\n"), ts)) {
                        prec = info.precedence;
                        kind = ek;
                        break;
                    }
                }
                // C casts take only simple operands: `(x) * y` stays a multiplication
                if (prec != 0 and atom_is_maybe_cast) break :atoms;
                if (t.kind == .identifier and std.mem.eql(u8, ts, "unsigned")) {
                    kind = .unsigned;
                    prec = 2;
                }
                if (t.kind == .identifier and std.mem.eql(u8, ts, "cast")) cast: {
                    const open = token.at(tokens, it + 1);
                    if (!std.mem.eql(u8, token.str(text, open), "(")) {
                        try result.msgs.pushPrint(a, .malformed_input, t.range, "Expected `(` following `cast`.", .{});
                        break :cast;
                    }
                    it += 2;
                    var type_parse = try fromTokens(c, a, text, tokens, it, max_precedence, 1);
                    result.msgs.concatInPlace(&type_parse.msgs);
                    it = type_parse.last_token;
                    if (!isSym(text, token.at(tokens, it), ")")) {
                        try result.msgs.pushPrint(a, .malformed_input, t.range, "Missing `)`.", .{});
                    }
                    if (type_parse.expr == nil) {
                        try result.msgs.pushPrint(a, .malformed_input, t.range, "Expected type in `cast(...)`.", .{});
                    } else {
                        kind = .cast;
                        prec = 2;
                        cast_expr = type_parse.expr;
                    }
                }
                if (prec != 0) {
                    try prefixes.append(a, .{ .kind = kind, .range = t.range, .cast_type_expr = cast_expr });
                    it += 1;
                    got_prefix = true;
                }
            }

            if (atom == nil or atom_is_maybe_cast) {
                var got_new_atom = false;
                const maybe_cast = if (atom_is_maybe_cast) atom else nil;
                atom_is_maybe_cast = false;

                // resolution qualifiers: `module:`, `foo.dll!`
                var qualifier: []const u8 = "";
                {
                    var chain_range: core.Range = .{};
                    while (qualifiers) {
                        const t = token.at(tokens, it);
                        var is_qualifier = false;
                        if (t.kind == .identifier or t.kind == .string_literal) {
                            var ext_count: usize = 0;
                            const dot = token.at(tokens, it + 1);
                            const ext = token.at(tokens, it + 2);
                            if (dot.kind == .symbol and ext.kind == .identifier and std.mem.eql(u8, token.str(text, dot), ".")) ext_count = 2;
                            const n = token.at(tokens, it + 1 + ext_count);
                            if (isSym(text, n, ":") or isSym(text, n, "!")) {
                                is_qualifier = true;
                                it += 2 + ext_count;
                                const q_range = t.range.join(.{ .min = t.range.min, .max = n.range.min });
                                chain_range = if (chain_range.max == chain_range.min) q_range else q_range.join(chain_range);
                            }
                        }
                        if (!is_qualifier) break;
                    }
                    qualifier = text[@min(chain_range.min, text.len)..@min(chain_range.max, text.len)];
                }

                // a nested expression, `(...)`
                if (!got_new_atom) {
                    const t = token.at(tokens, it);
                    if (isSym(text, t, "(")) {
                        it += 1;
                        var nested = try fromTokens(c, a, text, tokens, it, max_precedence, 1);
                        result.msgs.concatInPlace(&nested.msgs);
                        atom = nested.expr;
                        it = nested.last_token;
                        atom_is_maybe_cast = true;
                        got_new_atom = true;
                        if (!isSym(text, token.at(tokens, it), ")")) {
                            try result.msgs.pushPrint(a, .malformed_input, t.range, "Missing `)`.", .{});
                        } else {
                            it += 1;
                        }
                    }
                }

                // an assembly-style dereference, `[...]`
                if (atom == nil and !got_new_atom) {
                    const t = token.at(tokens, it);
                    if (isSym(text, t, "[")) {
                        it += 1;
                        var nested = try fromTokens(c, a, text, tokens, it, max_precedence, 1);
                        result.msgs.concatInPlace(&nested.msgs);
                        atom = nested.expr;
                        it = nested.last_token;
                        got_new_atom = true;
                        if (nested.expr == nil) {
                            try result.msgs.pushPrint(a, .malformed_input, t.range, "Expected expression following `[`.", .{});
                        } else {
                            const type_expr = try expr_.push(a, .type_ident, t.range);
                            type_expr.type_key = try keys.consPtr(c, c.base.primary_module.arch, keys.basic(.u64), 1, 0);
                            const casted = atom;
                            const cast = try expr_.push(a, .cast, t.range);
                            expr_.pushChild(cast, type_expr);
                            expr_.pushChild(cast, casted);
                            atom = try expr_.push(a, .deref, t.range);
                            expr_.pushChild(atom, cast);
                        }
                        if (!isSym(text, token.at(tokens, it), "]")) {
                            try result.msgs.pushPrint(a, .malformed_input, t.range, "Missing `]`.", .{});
                        } else {
                            it += 1;
                        }
                    }
                }

                // an identifier
                if (!got_new_atom) {
                    var t = token.at(tokens, it);
                    if (isIdent(text, t, "struct") or isIdent(text, t, "union") or isIdent(text, t, "enum") or isIdent(text, t, "class") or isIdent(text, t, "typename")) {
                        it += 1;
                        t = token.at(tokens, it);
                    }
                    if (t.kind == .identifier) {
                        var ident = token.str(text, t);
                        if (ident.len >= 2 and ident[0] == '`' and ident[ident.len - 1] == '`') ident = ident[1 .. ident.len - 1];
                        atom = try expr_.push(a, .leaf_identifier, t.range);
                        atom.string = ident;
                        it += 1;
                        got_new_atom = true;
                    }
                    if (got_new_atom) {
                        const hash = token.at(tokens, it);
                        const num = token.at(tokens, it + 1);
                        if (isSym(text, hash, "#")) {
                            if (num.kind == .numeric) {
                                atom.disambiguator = token.str(text, num);
                                it += 2;
                            } else {
                                try result.msgs.pushPrint(a, .malformed_input, num.range, "Expected disambiguating number after `#`.", .{});
                            }
                        }
                    }
                }

                // a number
                if (!got_new_atom) {
                    const t = token.at(tokens, it);
                    const ts = token.str(text, t);
                    if (t.kind == .numeric) {
                        it += 1;
                        if (std.mem.findScalar(u8, ts, '.') == null) {
                            atom = try expr_.push(a, .leaf_u64, t.range);
                            atom.value.int = strings.u64FromCRules(ts) orelse 0;
                        } else {
                            const val = strings.f64FromStr(ts);
                            if (std.ascii.findIgnoreCase(ts, "f") != null) {
                                atom = try expr_.push(a, .leaf_f32, t.range);
                                atom.value.float32 = @floatCast(val);
                            } else {
                                atom = try expr_.push(a, .leaf_f64, t.range);
                                atom.value.float64 = val;
                            }
                        }
                        got_new_atom = true;
                    }
                }

                // a character
                if (!got_new_atom) {
                    const t = token.at(tokens, it);
                    const ts = token.str(text, t);
                    if (t.kind == .char_literal) {
                        it += 1;
                        if (ts.len > 1 and ts[0] == '\'' and ts[1] != '\'') {
                            const raw = try strings.rawFromEscaped(a, ts[1 .. ts.len - 1]);
                            atom = try expr_.push(a, .leaf_u64, t.range);
                            atom.value.int = if (raw.len > 0) raw[0] else 0;
                            got_new_atom = true;
                        } else {
                            try result.msgs.pushPrint(a, .malformed_input, t.range, "Malformed character literal.", .{});
                        }
                    }
                }

                // a string, or a path where the qualifier is `file` or `folder`
                if (!got_new_atom) {
                    const t = token.at(tokens, it);
                    const ts = token.str(text, t);
                    if (t.kind == .string_literal) {
                        const is_path = std.mem.eql(u8, qualifier, "file") or std.mem.eql(u8, qualifier, "folder");
                        const inner = if (ts.len >= 2) ts[1 .. ts.len - 1] else "";
                        atom = try expr_.push(a, if (is_path) .leaf_file_path else .leaf_string_literal, t.range);
                        atom.string = try strings.rawFromEscaped(a, inner);
                        it += 1;
                        got_new_atom = true;
                    }
                }

                if (atom != nil and qualifier.len != 0) atom.qualifier = qualifier;

                // a new atom after a parenthesized one: the first was a C cast's type
                if (got_new_atom and maybe_cast != nil) {
                    try prefixes.append(a, .{ .kind = .cast, .range = maybe_cast.range, .cast_type_expr = maybe_cast });
                }
            }
            // a prefix operator with no atom yet: more may follow (`**pp`;
            // emanspeaks, #315: the reference stops after one)
            done = (!atom_is_maybe_cast or atom == nil) and !(atom == nil and got_prefix);
        }

        // postfix operators
        if (atom != nil) while (it < it_opl) {
            const t = token.at(tokens, it);
            const ts = token.str(text, t);
            var is_postfix = false;
            if (max_prec >= 1 and (isSym(text, t, ".") or isSym(text, t, "->"))) {
                is_postfix = true;
                it += 1;
                const member = token.at(tokens, it);
                const good = member.kind == .identifier;
                const lhs = atom;
                atom = try expr_.push(a, .member_access, t.range);
                expr_.pushChild(atom, lhs);
                if (good) {
                    const rhs = try expr_.push(a, .leaf_identifier, member.range);
                    rhs.string = token.str(text, member);
                    expr_.pushChild(atom, rhs);
                    it += 1;
                } else {
                    try result.msgs.pushPrint(a, .malformed_input, t.range, "Missing member name after `{s}`.", .{ts});
                }
            }
            if (isSym(text, t, "[")) {
                is_postfix = true;
                it += 1;
                var idx_parse = try fromTokens(c, a, text, tokens, it, max_precedence, 1);
                result.msgs.concatInPlace(&idx_parse.msgs);
                it = idx_parse.last_token;
                if (idx_parse.expr != nil) {
                    const array_expr = atom;
                    atom = try expr_.push(a, .array_index, t.range);
                    expr_.pushChild(atom, array_expr);
                    expr_.pushChild(atom, idx_parse.expr);
                }
                if (!isSym(text, token.at(tokens, it), "]")) {
                    try result.msgs.pushPrint(a, .malformed_input, t.range, "Unclosed `[`.", .{});
                } else {
                    it += 1;
                }
            }
            if (isSym(text, t, "(")) {
                is_postfix = true;
                it += 1;
                const callee = atom;
                const call = try expr_.push(a, .call, t.range);
                call.string = callee.string;
                expr_.pushChild(call, callee);
                var args = try fromTokens(c, a, text, tokens, it, max_precedence, std.math.maxInt(u64));
                result.msgs.concatInPlace(&args.msgs);
                it = args.last_token;
                if (args.expr != nil) {
                    call.last.next = args.expr;
                    args.expr.prev = call.last;
                    var arg = args.expr;
                    while (arg != nil) : (arg = arg.next) call.last = arg;
                }
                atom = call;
                const close = token.at(tokens, it);
                if (!isSym(text, close, ")")) {
                    try result.msgs.pushPrint(a, .malformed_input, t.range, "Unclosed `(`.", .{});
                    call.range.max = text.len;
                } else {
                    call.range = call.range.join(close.range);
                    it += 1;
                }
            }
            if (isIdent(text, t, "as")) {
                it += 1;
                var type_parse = try parseTokens(c, a, text, tokens, it, max_precedence, 1, qualifiers);
                result.msgs.concatInPlace(&type_parse.msgs);
                it = type_parse.last_token;
                if (type_parse.expr == nil) {
                    try result.msgs.pushPrint(a, .malformed_input, t.range, "Expected type following `as`.", .{});
                } else {
                    const rhs = atom;
                    atom = try expr_.push(a, .cast, t.range);
                    expr_.pushChild(atom, type_parse.expr);
                    expr_.pushChild(atom, rhs);
                }
            }
            if (!is_postfix) break;
        };

        // `unsigned` alone is `unsigned int`
        if (atom == nil and prefixes.items.len != 0 and prefixes.items[0].kind == .unsigned) {
            atom = try expr_.push(a, .leaf_identifier, prefixes.items[0].cast_type_expr.range);
            atom.string = "int";
        }

        // the prefix operators applied, the last innermost (#315; the
        // reference applies the first innermost)
        if (atom != nil) {
            var i = prefixes.items.len;
            while (i > 0) {
                i -= 1;
                const p = prefixes.items[i];
                const rhs = atom;
                atom = try expr_.push(a, p.kind, p.range);
                if (p.kind == .cast) expr_.pushChild(atom, p.cast_type_expr);
                expr_.pushChild(atom, rhs);
            }
        } else if (prefixes.items.len != 0) {
            try result.msgs.pushPrint(a, .malformed_input, prefixes.items[prefixes.items.len - 1].range, "Missing expression.", .{});
        }

        // binary operators and the ternary
        if (atom != nil) while (it < it_opl) {
            const start_it = it;
            const t = token.at(tokens, it);
            const ts = token.str(text, t);
            {
                var bin_prec: i64 = 0;
                var bin_kind: ExprKind = .nil;
                for (1..ExprKind.count) |k| {
                    const ek: ExprKind = @fromBackingInt(@as(u32, @intCast(k)));
                    const info = ek.opInfo();
                    if (info.kind == .binary and std.mem.eql(u8, std.mem.trim(u8, info.sep, " \t\r\n"), ts)) {
                        bin_prec = info.precedence;
                        bin_kind = ek;
                        break;
                    }
                }
                if (bin_prec != 0 and bin_prec <= max_prec) {
                    var rhs_parse = try parseTokens(c, a, text, tokens, it + 1, bin_prec - 1, 1, qualifiers);
                    result.msgs.concatInPlace(&rhs_parse.msgs);
                    it = rhs_parse.last_token;
                    if (rhs_parse.expr == nil and bin_kind == .mul) {
                        // an unfinished `*` is a pointer type
                        const target = atom;
                        atom = try expr_.push(a, .ptr, t.range);
                        expr_.pushChild(atom, target);
                    } else if (rhs_parse.expr == nil) {
                        try result.msgs.pushPrint(a, .malformed_input, t.range, "Missing right-hand-side of `{s}`.", .{ts});
                    } else {
                        const lhs = atom;
                        atom = try expr_.push(a, bin_kind, t.range);
                        expr_.pushChild(atom, lhs);
                        expr_.pushChild(atom, rhs_parse.expr);
                    }
                }
            }
            if (isSym(text, t, "?") and 13 <= max_prec) {
                it += 1;
                var mid = try parseTokens(c, a, text, tokens, it, max_precedence, 1, false);
                it = mid.last_token;
                result.msgs.concatInPlace(&mid.msgs);
                if (mid.expr == nil) try result.msgs.pushPrint(a, .malformed_input, t.range, "Expected expression after `?`.", .{});
                var got_colon = false;
                var colon: Token = .{};
                const colon_maybe = token.at(tokens, it);
                if (!isSym(text, colon_maybe, ":")) {
                    try result.msgs.pushPrint(a, .malformed_input, t.range, "Expected `:` after `?`.", .{});
                } else {
                    got_colon = true;
                    colon = colon_maybe;
                    it += 1;
                }
                var rhs = try parseTokens(c, a, text, tokens, it, max_precedence, 1, qualifiers);
                if (got_colon) {
                    it = rhs.last_token;
                    result.msgs.concatInPlace(&rhs.msgs);
                    if (rhs.expr == nil) try result.msgs.pushPrint(a, .malformed_input, colon.range, "Expected expression after `:`.", .{});
                }
                if (atom != nil and mid.expr != nil and rhs.expr != nil) {
                    const lhs = atom;
                    atom = try expr_.push(a, .ternary, t.range);
                    expr_.pushChild(atom, lhs);
                    expr_.pushChild(atom, mid.expr);
                    expr_.pushChild(atom, rhs.expr);
                }
            }
            if (it == start_it) break;
        };

        if (atom == nil) break :chain;
        if (result.expr == nil) {
            atom.prev = nil;
            atom.next = nil;
            result.expr = atom;
            result.last_expr = atom;
        } else {
            result.last_expr.next = atom;
            atom.prev = result.last_expr;
            atom.next = nil;
            result.last_expr = atom;
        }
        chain_count += 1;
    }
    result.last_token = it;
    return result;
}
