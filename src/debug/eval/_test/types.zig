//! The type graph over the debug information of rstd's C and Zig test
//! programs, and over the evaluator's own types: kinds, sizes, members,
//! enum values, unwrapping, matching, and names.

const std = @import("std");
const rstd = @import("rstd");
const bins = @import("rstd_test_bins");
const eval = @import("../__root__.zig");
const Fixture = @import("fixture.zig").Fixture;

const testing = std.testing;
const core = eval.core;
const keys = eval.types.keys;
const cache = eval.types.cache;
const ops = eval.types.ops;

test "C: a struct's kind, size, members and name" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, 0x140000000);
    defer f.deinit();
    const point = try f.typeKey("point");
    try testing.expectEqual(core.TypeKind.@"struct", keys.kindFromKey(point));
    try testing.expectEqual(@as(u64, 16), keys.byteSizeFromKey(&f.c, point));
    try testing.expectEqualStrings("point", try f.typeString(point));
    const members = try cache.dataMembers(&f.c, point);
    try testing.expectEqual(@as(usize, 3), members.len);
    // the converter names C's basic types by aliases of the evaluator's
    const want = [_]struct { []const u8, u64, core.TypeKind, []const u8 }{
        .{ "x", 0, .s32, "int32" }, .{ "y", 4, .s32, "int32" }, .{ "weight", 8, .f64, "double" },
    };
    for (want, members) |w, m| {
        try testing.expectEqualStrings(w[0], m.name);
        try testing.expectEqual(w[1], m.off);
        try testing.expectEqual(core.TypeKind.alias, keys.kindFromKey(m.type_key));
        try testing.expectEqualStrings(w[3], try f.typeString(m.type_key));
        try testing.expect((try ops.unwrap(&f.c, m.type_key, ops.Unwrap.aliases)).eql(keys.basic(w[2])));
    }
    try testing.expectEqual(@as(u64, 8), (try cache.memberFromName(&f.c, point, "weight")).off);
    try testing.expectEqual(core.MemberKind.null, (try cache.memberFromName(&f.c, point, "z")).kind);
    const filtered = try cache.dataMembersFiltered(&f.c, point, "wei");
    try testing.expectEqual(@as(usize, 1), filtered.len);
    try testing.expectEqualStrings("weight", filtered[0].name);
}

test "C: a union and an enum" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, 0x140000000);
    defer f.deinit();
    const number = try f.typeKey("number");
    try testing.expectEqual(core.TypeKind.@"union", keys.kindFromKey(number));
    try testing.expectEqual(@as(u64, 4), keys.byteSizeFromKey(&f.c, number));
    const nm = try cache.dataMembers(&f.c, number);
    try testing.expectEqual(@as(usize, 2), nm.len);
    try testing.expectEqual(@as(u64, 0), nm[1].off);

    const color = try f.typeKey("color");
    try testing.expectEqual(core.TypeKind.@"enum", keys.kindFromKey(color));
    const vals = try cache.enumVals(&f.c, color);
    try testing.expectEqual(@as(usize, 3), vals.len);
    try testing.expectEqualStrings("color_green", vals[1].name);
    try testing.expectEqual(@as(u64, 5), vals[1].val);
    try testing.expectEqual(@as(u64, 6), (try cache.enumValFromName(&f.c, color, "color_blue")).val);
    // a value's name behind the enum's, as `Color_Red` is `Red`'s
    try testing.expectEqual(@as(u64, 6), (try cache.enumValFromName(&f.c, color, "blue")).val);
    try testing.expectEqualStrings("", (try cache.enumValFromName(&f.c, color, "purple")).name);
    try testing.expectEqual(@as(usize, 1), (try cache.enumValsFiltered(&f.c, color, "gre")).len);
    // an enum unwraps to the integer under it
    const under = try ops.unwrap(&f.c, color, ops.Unwrap.enums | ops.Unwrap.aliases);
    try testing.expect(kindIsInteger(keys.kindFromKey(under)));
}

fn kindIsInteger(k: core.TypeKind) bool {
    return eval.types.kinds.isInteger(k);
}

test "C: function types and their names" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, 0x140000000);
    defer f.deinit();
    const add = try f.symbolTypeKey("prog_add");
    try testing.expectEqual(core.TypeKind.function, keys.kindFromKey(add));
    try testing.expectEqualStrings("int32 (int32, int32)", try f.typeString(add));
    const scale = try f.symbolTypeKey("prog_scale");
    try testing.expectEqualStrings("double (point *, double)", try f.typeString(scale));
    const t = try cache.typeFromKey(&f.c, scale);
    try testing.expectEqual(@as(u64, 2), t.count);
    const p0 = (t.param_type_keys orelse return error.NoParams)[0];
    try testing.expectEqual(core.TypeKind.ptr, keys.kindFromKey(p0));
    try testing.expectEqual(@as(u64, 8), keys.byteSizeFromKey(&f.c, p0));
    try testing.expect((try ops.direct(&f.c, p0)).eql(try f.typeKey("point")));
    const counter = try f.symbolTypeKey("prog_counter");
    try testing.expect((try ops.unwrap(&f.c, counter, ops.Unwrap.aliases)).eql(keys.basic(.s32)));
    // an alias matches what it names
    try testing.expect(try ops.match(&f.c, counter, keys.basic(.s32)));
    const name = try f.symbolTypeKey("prog_name");
    try testing.expectEqual(core.TypeKind.array, keys.kindFromKey(name));
    try testing.expectEqual(@as(u64, 5), (try cache.typeFromKey(&f.c, name)).count);
}

test "constructed types: pointers, arrays, their sizes, names and matches" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, 0x140000000);
    defer f.deinit();
    const c = &f.c;
    const point = try f.typeKey("point");
    const pp = try keys.consPtr(c, .x64, point, 1, 0);
    try testing.expectEqualStrings("point *", try f.typeString(pp));
    try testing.expectEqual(@as(u64, 8), keys.byteSizeFromKey(c, pp));
    // made once per content
    try testing.expect(pp.eql(try keys.consPtr(c, .x64, point, 1, 0)));
    const arr = try keys.consArray(c, keys.basic(.s32), 4, 0);
    try testing.expectEqualStrings("int32 [4]", try f.typeString(arr));
    try testing.expectEqual(@as(u64, 16), keys.byteSizeFromKey(c, arr));
    const parr = try keys.consPtr(c, .x64, arr, 1, 0);
    try testing.expectEqualStrings("int32 (*)[4]", try f.typeString(parr));
    const ptr_array = try keys.consArray(c, try keys.consPtr(c, .x64, keys.basic(.u8), 1, 0), 3, 0);
    try testing.expectEqualStrings("uint8 *[3]", try f.typeString(ptr_array));
    const many = try keys.consPtr(c, .x64, keys.basic(.u8), 16, 0);
    try testing.expectEqualStrings("uint8 *.16", try f.typeString(many));

    // the pointer of the debug information matches the constructed one
    const scale = try cache.typeFromKey(c, try f.symbolTypeKey("prog_scale"));
    const rdi_pp = (scale.param_type_keys orelse return error.NoParams)[0];
    try testing.expect(!rdi_pp.eql(pp));
    try testing.expect(try ops.match(c, rdi_pp, pp));
    try testing.expect(!try ops.match(c, pp, try keys.consPtr(c, .x64, keys.basic(.s32), 1, 0)));
    try testing.expect(try ops.match(c, arr, try keys.consArray(c, keys.basic(.s32), 4, 0)));
    try testing.expect(!try ops.match(c, arr, try keys.consArray(c, keys.basic(.s32), 5, 0)));

    // unwrapping goes through one pointer at most
    try testing.expect((try ops.unwrap(c, parr, ops.Unwrap.all)).eql(arr));
    try testing.expect((try ops.unwrap(c, pp, ops.Unwrap.all_decorative)).eql(pp));
    try testing.expect(ops.promote(keys.basic(.u8)).eql(keys.basic(.s32)));
    try testing.expect(ops.promote(keys.basic(.u32)).eql(keys.basic(.u32)));

    // the default expansion follows one pointer to its struct
    try testing.expect((try ops.defaultExpansionTypeFromKey(c, pp)).eql(point));
    try testing.expect((try ops.defaultExpansionTypeFromKey(c, many)).eql(many));
    try testing.expect((try ops.defaultExpansionTypeFromKey(c, keys.basic(.s32))).isZero());
}

test "register types: the views of each lane width" {
    var f: Fixture = undefined;
    try f.init(bins.prog_c_pdb, bins.prog_c_image, 0x140000000);
    defer f.deinit();
    const rax = keys.reg(.x64, rstd.arch.regCodeFromName(rstd.arch.infoFromArch(.x64), "rax"));
    const t = try cache.typeFromKey(&f.c, rax);
    try testing.expectEqual(core.TypeKind.@"union", t.kind);
    try testing.expectEqualStrings("reg_64_bit", t.name);
    const names = [_][]const u8{ "u64", "u32s", "u16s", "u8s", "f32s" };
    const members = t.members orelse return error.NoMembers;
    try testing.expectEqual(names.len, members.len);
    for (names, members) |n, m| try testing.expectEqualStrings(n, m.name);
    try testing.expectEqualStrings("uint32 [2]", try f.typeString(members[1].type_key));
}

test "Zig: a struct, a slice and an optional, as the PDB describes them" {
    var f: Fixture = undefined;
    try f.init(bins.prog_zig_pdb, bins.prog_zig_image, 0x140000000);
    defer f.deinit();
    const c = &f.c;
    // Zig passes the optional and the struct by pointer, after a hidden
    // first parameter
    const fn_key = try f.symbolTypeKey("sliceLen");
    try testing.expectEqualStrings("unsigned long long (unsigned long long *, []const u8, ?u32 *, prog.Point *)", try f.typeString(fn_key));
    const t = try cache.typeFromKey(c, fn_key);
    try testing.expectEqual(core.TypeKind.function, t.kind);
    try testing.expectEqual(@as(u64, 4), t.count);
    const params = t.param_type_keys orelse return error.NoParams;

    // `[]const u8`: a struct of a pointer and a length
    const slice = params[1];
    try testing.expectEqual(core.TypeKind.@"struct", keys.kindFromKey(slice));
    try testing.expectEqual(@as(u64, 16), keys.byteSizeFromKey(c, slice));
    const sm = try cache.dataMembers(c, slice);
    try testing.expectEqual(@as(usize, 2), sm.len);
    try testing.expectEqualStrings("ptr", sm[0].name);
    try testing.expectEqual(core.TypeKind.ptr, keys.kindFromKey(sm[0].type_key));
    try testing.expectEqualStrings("len", sm[1].name);
    try testing.expectEqual(@as(u64, 8), sm[1].off);

    // `?u32`: the value and whether it is there
    const opt = try ops.unwrap(c, params[2], ops.Unwrap.all);
    try testing.expectEqual(core.TypeKind.@"struct", keys.kindFromKey(opt));
    try testing.expectEqualStrings("?u32", try f.typeString(opt));
    const om = try cache.dataMembers(c, opt);
    try testing.expect(om.len >= 2);

    // `*const Point`: a pointer to the struct, its members by offset
    const p = params[3];
    try testing.expectEqual(core.TypeKind.ptr, keys.kindFromKey(try ops.unwrap(c, p, ops.Unwrap.modifiers)));
    const point = try ops.unwrap(c, p, ops.Unwrap.all);
    try testing.expectEqual(core.TypeKind.@"struct", keys.kindFromKey(point));
    try testing.expectEqualStrings("prog.Point", try f.typeString(point));
    const pm = try cache.dataMembers(c, point);
    try testing.expectEqual(@as(usize, 3), pm.len);
    for (pm[1..], pm[0 .. pm.len - 1]) |m, prev| try testing.expect(m.off > prev.off);
    try testing.expectEqual(@as(u64, 16), keys.byteSizeFromKey(c, point));
}
