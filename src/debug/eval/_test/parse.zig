//! Expressions tokenized, parsed and written back as text, and the
//! messages of malformed ones at their places.

const std = @import("std");
const eval = @import("../__root__.zig");

const testing = std.testing;
const core = eval.core;
const Ctx = eval.Ctx;

const Fixture = struct {
    c: Ctx,
    arena: std.heap.ArenaAllocator,

    fn init(f: *Fixture) void {
        f.* = .{ .c = .init(testing.allocator), .arena = .init(testing.allocator) };
        f.c.selectBase(.{});
    }

    fn deinit(f: *Fixture) void {
        f.arena.deinit();
        f.c.deinit();
    }

    fn parse(f: *Fixture, text: []const u8) !core.Parse {
        return eval.parse.fromString(&f.c, f.arena.allocator(), text);
    }

    /// `text` parsed and written back.
    fn roundTrip(f: *Fixture, text: []const u8) ![]const u8 {
        const p = try f.parse(text);
        return eval.expr.toString(&f.c, f.arena.allocator(), p.expr, "");
    }
};

test "tokens: identifiers, numbers, strings, maximum munch of symbols" {
    var f: Fixture = undefined;
    f.init();
    defer f.deinit();
    // `<<=` is not among the reference's symbols: it is `<<` and `=`
    const text = "a->b <<= 0x1F + 'c' \"s\\\"t\" 1.5e3 ns::f<int> -- rest";
    const tokens = try eval.token.fromText(f.arena.allocator(), text);
    const want = [_]struct { core.TokenKind, []const u8 }{
        .{ .identifier, "a" },  .{ .symbol, "->" },             .{ .identifier, "b" },
        .{ .symbol, "<<" },     .{ .symbol, "=" },              .{ .numeric, "0x1F" },
        .{ .symbol, "+" },      .{ .char_literal, "'c'" },      .{ .string_literal, "\"s\\\"t\"" },
        .{ .numeric, "1.5e3" }, .{ .identifier, "ns::f<int>" },
    };
    try testing.expectEqual(want.len, tokens.len);
    for (want, tokens) |w, t| {
        try testing.expectEqual(w[0], t.kind);
        try testing.expectEqualStrings(w[1], eval.token.str(text, t));
    }
}

test "precedence: binary operators group as C's do" {
    var f: Fixture = undefined;
    f.init();
    defer f.deinit();
    const p = try f.parse("a + b * c");
    try testing.expectEqual(core.ExprKind.add, p.expr.kind);
    try testing.expectEqual(core.ExprKind.leaf_identifier, p.expr.first.kind);
    try testing.expectEqual(core.ExprKind.mul, p.expr.last.kind);
    try testing.expectEqualStrings("a + b * c", try f.roundTrip("a + b * c"));
    try testing.expectEqualStrings("(a + b) * c", try f.roundTrip("(a + b) * c"));
    try testing.expectEqualStrings("a - b - c", try f.roundTrip("a - b - c"));
    try testing.expectEqualStrings("a << 2 < b == c & d ^ e | f && g || h", try f.roundTrip("a<<2<b==c&d^e|f&&g||h"));
    const sub = try f.parse("a - b - c");
    try testing.expectEqual(core.ExprKind.sub, sub.expr.first.kind);
}

test "prefix operators, the ternary, and chains" {
    var f: Fixture = undefined;
    f.init();
    defer f.deinit();
    try testing.expectEqualStrings("-x", try f.roundTrip("-x"));
    try testing.expectEqualStrings("*p + 1", try f.roundTrip("*p + 1"));
    try testing.expectEqualStrings("&a[2]", try f.roundTrip("&a[2]"));
    try testing.expectEqualStrings("sizeof x", try f.roundTrip("sizeof x"));
    // equal precedence takes no parentheses, as in the reference
    try testing.expectEqualStrings("--x", try f.roundTrip("-(-x)"));
    // prefix operators stack, the last innermost (#315)
    const stacked = try f.parse("**pp");
    try testing.expectEqual(core.ExprKind.deref, stacked.expr.kind);
    try testing.expectEqual(core.ExprKind.deref, stacked.expr.first.kind);
    try testing.expectEqualStrings("pp", stacked.expr.first.first.string);
    const neg_deref = try f.parse("-*p");
    try testing.expectEqual(core.ExprKind.neg, neg_deref.expr.kind);
    try testing.expectEqual(core.ExprKind.deref, neg_deref.expr.first.kind);
    // a C cast is the innermost of the prefixes before it
    const cast = try f.parse("*(int *)0x10");
    try testing.expectEqual(core.ExprKind.deref, cast.expr.kind);
    try testing.expectEqual(core.ExprKind.cast, cast.expr.first.kind);
    const lone = try f.parse("**");
    try testing.expect(lone.expr.isNil());
    const m = lone.msgs.first orelse return error.NoMessage;
    try testing.expectEqualStrings("Missing expression.", m.text);
    try testing.expectEqual(@as(u64, 1), m.range.min);
    const t = try f.parse("a ? 1 : c + 1");
    try testing.expectEqual(core.ExprKind.ternary, t.expr.kind);
    try testing.expectEqual(core.ExprKind.add, t.expr.last.kind);
    // operands of lower precedence than their parent are parenthesized
    try testing.expectEqualStrings("a ? 1 : (c + 1)", try f.roundTrip("a ? 1 : c + 1"));
    // no qualifier in a ternary's middle part (#315), but one in brackets
    // there, and after the `:`
    const q = try f.parse("a ? b : c");
    try testing.expect(q.msgs.first == null);
    try testing.expectEqual(core.ExprKind.ternary, q.expr.kind);
    try testing.expectEqualStrings("b", q.expr.first.next.string);
    try testing.expectEqualStrings("a ? b : c", try f.roundTrip("a ? b : c"));
    try testing.expectEqualStrings("a ? (b + c) : d", try f.roundTrip("a ? b + c : d"));
    const nested = try f.parse("a ? b ? c : d : e");
    try testing.expectEqual(core.ExprKind.ternary, nested.expr.first.next.kind);
    try testing.expectEqualStrings("e", nested.expr.last.string);
    const qm = try f.parse("a ? (mod:x) : mod:y");
    try testing.expectEqualStrings("mod", qm.expr.first.next.qualifier);
    try testing.expectEqualStrings("mod", qm.expr.last.qualifier);
    const qual = try f.parse("mod:x");
    try testing.expectEqualStrings("mod", qual.expr.qualifier);
    try testing.expectEqualStrings("x", qual.expr.string);
    const chain = try f.parse("a, b; c");
    try testing.expectEqual(core.ExprKind.leaf_identifier, chain.expr.kind);
    try testing.expectEqualStrings("b", chain.expr.next.string);
    try testing.expectEqualStrings("c", chain.last_expr.string);
}

test "postfix: members, arrows, indexing and calls" {
    var f: Fixture = undefined;
    f.init();
    defer f.deinit();
    const m = try f.parse("p.x");
    try testing.expectEqual(core.ExprKind.member_access, m.expr.kind);
    try testing.expectEqualStrings("p", m.expr.first.string);
    try testing.expectEqualStrings("x", m.expr.last.string);
    try testing.expectEqualStrings("p.x", try f.roundTrip("p->x"));
    const idx = try f.parse("arr[i + 1]");
    try testing.expectEqual(core.ExprKind.array_index, idx.expr.kind);
    try testing.expectEqual(core.ExprKind.add, idx.expr.last.kind);
    try testing.expectEqualStrings("arr[(i + 1)]", try f.roundTrip("arr[i+1]"));
    const call = try f.parse("f(a, b + 1)");
    try testing.expectEqual(core.ExprKind.call, call.expr.kind);
    try testing.expectEqualStrings("f(a, b + 1)", try f.roundTrip("f(a,b+1)"));
    try testing.expectEqualStrings("a.b[2].c", try f.roundTrip("a.b[2].c"));
}

test "numbers, characters and strings become leaves with values" {
    var f: Fixture = undefined;
    f.init();
    defer f.deinit();
    const hex = try f.parse("0x10");
    try testing.expectEqual(core.ExprKind.leaf_u64, hex.expr.kind);
    try testing.expectEqual(@as(u64, 16), hex.expr.value.int);
    const flt = try f.parse("2.5");
    try testing.expectEqual(core.ExprKind.leaf_f64, flt.expr.kind);
    try testing.expectEqual(@as(f64, 2.5), flt.expr.value.float64);
    const f32_ = try f.parse("2.5f");
    try testing.expectEqual(core.ExprKind.leaf_f32, f32_.expr.kind);
    const ch = try f.parse("'A'");
    try testing.expectEqual(core.ExprKind.leaf_u64, ch.expr.kind);
    try testing.expectEqual(@as(u64, 'A'), ch.expr.value.int);
    const s = try f.parse("\"a\\nb\"");
    try testing.expectEqual(core.ExprKind.leaf_string_literal, s.expr.kind);
    try testing.expectEqualStrings("a\nb", s.expr.string);
}

test "casts: cast(T), C casts of built-in types, and pointers" {
    var f: Fixture = undefined;
    f.init();
    defer f.deinit();
    const a = f.arena.allocator();
    // the type of a C cast is an expression until the IR resolves it: an
    // unfinished `*` is a pointer of its operand
    const c1 = try f.parse("(int32 *)p");
    try testing.expectEqual(core.ExprKind.cast, c1.expr.kind);
    try testing.expectEqual(core.ExprKind.ptr, c1.expr.first.kind);
    try testing.expectEqualStrings("p", c1.expr.last.string);
    const k1 = try eval.parse.typeKeyFromExpr(&f.c, c1.expr.first);
    try testing.expectEqualStrings("int32 *", try eval.types.string.fromKey(&f.c, a, k1));
    const c2 = try f.parse("cast(uint8 *)x + 1");
    try testing.expectEqual(core.ExprKind.add, c2.expr.kind);
    try testing.expectEqual(core.ExprKind.cast, c2.expr.first.kind);
    const c3 = try f.parse("cast(unsigned char)x");
    try testing.expectEqual(core.ExprKind.unsigned, c3.expr.first.kind);
    try testing.expectEqualStrings("cast(unsigned char)x", try f.roundTrip("cast(unsigned char)x"));
    const c4 = try f.parse("x as double");
    try testing.expectEqual(core.ExprKind.cast, c4.expr.kind);
    try testing.expectEqualStrings("double", c4.expr.first.string);
    // `[x]` reads the pointer-sized value at `x`
    const d = try f.parse("[rsp + 8]");
    try testing.expectEqual(core.ExprKind.deref, d.expr.kind);
    try testing.expectEqual(core.ExprKind.cast, d.expr.first.kind);
    try testing.expectEqualStrings("uint64 *", try eval.types.string.fromKey(&f.c, a, d.expr.first.first.type_key));
    // a parenthesized name that is not a type stays an expression
    try testing.expectEqualStrings("a - b", try f.roundTrip("(a) - b"));
}

test "malformed expressions carry messages at their places" {
    var f: Fixture = undefined;
    f.init();
    defer f.deinit();
    const open = try f.parse("(a + b");
    try testing.expect(open.msgs.count > 0);
    try testing.expectEqual(core.MsgKind.malformed_input, open.msgs.max_kind);
    const missing = try f.parse("a +");
    try testing.expect(missing.msgs.count > 0);
    const m = missing.msgs.first orelse return error.NoMessage;
    try testing.expectEqual(@as(u64, 2), m.range.min);
}
