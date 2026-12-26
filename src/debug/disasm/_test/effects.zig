//! Instructions by what they do, from their bytes.

const std = @import("std");
const rstd = @import("rstd");
const effects = @import("../effects.zig");

const testing = std.testing;
const entry = rstd.unwind.entry;
const Inst = entry.Inst;
const Source = entry.Source;

const base: u64 = 0x1_4000_1000;
const rcx: entry.Reg = 1;
const rbx: entry.Reg = 3;
const r9: entry.Reg = 9;

fn one(bytes: []const u8) !Inst {
    var out: std.ArrayList(Inst) = .empty;
    defer out.deinit(testing.allocator);
    try testing.expect(try effects.decode(testing.allocator, &out, base, bytes));
    try testing.expectEqual(@as(usize, 1), out.items.len);
    try testing.expectEqual(bytes.len, out.items[0].size);
    return out.items[0];
}

fn expectLoad(bytes: []const u8, reg: entry.Reg, source: Source) !void {
    const i = try one(bytes);
    const l = i.load orelse return error.NoLoad;
    try testing.expectEqual(reg, l.reg);
    try testing.expectEqual(source, l.source);
    try testing.expectEqual(entry.bit(reg), i.writes);
}

test "effects: what a register gets" {
    // mov ecx, 14; mov rcx, -1; mov r9, rbx; mov ecx, ebx
    try expectLoad(&.{ 0xb9, 0x0e, 0, 0, 0 }, rcx, .{ .constant = 14 });
    try expectLoad(&.{ 0x48, 0xc7, 0xc1, 0xff, 0xff, 0xff, 0xff }, rcx, .{ .constant = std.math.maxInt(u64) });
    try expectLoad(&.{ 0x49, 0x89, 0xd9 }, r9, .{ .register = .{ .reg = rbx } });
    try expectLoad(&.{ 0x89, 0xd9 }, rcx, .{ .register = .{ .reg = rbx, .size = 4 } });
    // mov rcx, [rsp + 0x40]; lea rcx, [rsp + 0x30]; xor ecx, ecx
    try expectLoad(&.{ 0x48, 0x8b, 0x4c, 0x24, 0x40 }, rcx, .{ .memory = .{ .base = entry.rsp, .off = 0x40, .size = 8 } });
    try expectLoad(&.{ 0x48, 0x8d, 0x4c, 0x24, 0x30 }, rcx, .{ .register = .{ .reg = entry.rsp, .off = 0x30 } });
    try expectLoad(&.{ 0x31, 0xc9 }, rcx, .{ .constant = 0 });
    // lea rcx, [rip + 0x10]
    try expectLoad(&.{ 0x48, 0x8d, 0x0d, 0x10, 0, 0, 0 }, rcx, .{ .constant = base + 7 + 0x10 });
    // mov cl, bl; movzx ecx, bl; add ecx, ebx; mov rcx, gs:[rbx]
    for ([_][]const u8{ &.{ 0x88, 0xd9 }, &.{ 0x0f, 0xb6, 0xcb }, &.{ 0x01, 0xd9 }, &.{ 0x65, 0x48, 0x8b, 0x0b } }) |x| {
        const i = try one(x);
        try testing.expectEqual(null, i.load);
        try testing.expectEqual(entry.bit(rcx), i.writes);
    }
    // lea rcx, [rsp + rax*4 + 8]
    const indexed = try one(&.{ 0x48, 0x8d, 0x4c, 0x84, 0x08 });
    try testing.expectEqual(null, indexed.load);
    try testing.expectEqual(entry.rsp, indexed.indexed_base.?);
}

test "effects: stores and the stack" {
    // mov [rsp + 8], rcx
    const home = try one(&.{ 0x48, 0x89, 0x4c, 0x24, 0x08 });
    try testing.expect(home.writes_memory);
    const s = home.store orelse return error.NoStore;
    try testing.expectEqual(entry.Slot{ .base = entry.rsp, .off = 8, .size = 8 }, s.slot);
    try testing.expectEqual(rcx, s.reg.?);
    // add dword [rbx + 4], eax: not what eax has
    const sum = (try one(&.{ 0x01, 0x43, 0x04 })).store orelse return error.NoStore;
    try testing.expectEqual(null, sum.reg);
    try testing.expectEqual(@as(u8, 4), sum.slot.size);
    // mov [rbx + rax], ecx; rep stosb
    for ([_][]const u8{ &.{ 0x89, 0x0c, 0x03 }, &.{ 0xf3, 0xaa } }) |x| {
        const i = try one(x);
        try testing.expect(i.writes_memory);
        try testing.expectEqual(null, i.store);
    }
    // push rbx; pop rbx; sub rsp, 0x28; add rsp, 0x28; sub rsp, rax; mov rsp, rbp
    const want = [_]struct { []const u8, ?i64 }{
        .{ &.{0x53}, -8 },                        .{ &.{0x5b}, 8 },
        .{ &.{ 0x48, 0x83, 0xec, 0x28 }, -0x28 }, .{ &.{ 0x48, 0x83, 0xc4, 0x28 }, 0x28 },
        .{ &.{ 0x48, 0x29, 0xc4 }, null },        .{ &.{ 0x48, 0x89, 0xec }, null },
        .{ &.{0x90}, 0 },
        // ret; ret 8: out of the function
                                .{ &.{0xc3}, 0 },
        .{ &.{ 0xc2, 8, 0 }, 0 },
    };
    for (want) |w| try testing.expectEqual(w[1], (try one(w[0])).sp_delta);
}

test "effects: where instructions go on" {
    const F = Inst.Flow;
    const want = [_]struct { []const u8, F }{
        // call +0x10; call rbx; call [rip + 0x10]; call [rax + rbx]
        .{ &.{ 0xe8, 0x10, 0, 0, 0 }, .{ .call = .{ .addr = base + 0x15 } } },
        .{ &.{ 0xff, 0xd3 }, .{ .call = .{ .source = .{ .register = .{ .reg = rbx } } } } },
        .{ &.{ 0xff, 0x15, 0x10, 0, 0, 0 }, .{ .call = .{ .pointer = base + 0x16 } } },
        .{ &.{ 0xff, 0x14, 0x18 }, .{ .call = .unknown } },
        // je +2; jmp +2; jmp [rip + 0x10]; jmp rax; ret; int3; nop
        .{ &.{ 0x74, 0x02 }, .{ .branch = base + 4 } },
        .{ &.{ 0xeb, 0x02 }, .{ .jump = base + 4 } },
        .{ &.{ 0xff, 0x25, 0x10, 0, 0, 0 }, .leave },
        .{ &.{ 0xff, 0xe0 }, .jump_unknown },
        .{ &.{0xc3}, .leave },
        .{ &.{0xcc}, .leave },
        .{ &.{0x90}, .next },
        // lea rcx, [rip + 0x10]
        .{ &.{ 0x48, 0x8d, 0x0d, 0x10, 0, 0, 0 }, .{ .code_address = base + 0x17 } },
    };
    for (want) |w| try testing.expectEqual(w[1], (try one(w[0])).flow);
    const call = try one(&.{ 0xe8, 0x10, 0, 0, 0 });
    try testing.expectEqual(entry.volatile_regs, call.writes);
    try testing.expectEqual(@as(?i64, 0), call.sp_delta);
}

test "effects: bytes that do not decode" {
    var out: std.ArrayList(Inst) = .empty;
    defer out.deinit(testing.allocator);
    try testing.expect(!try effects.decode(testing.allocator, &out, base, &.{ 0x90, 0x06 }));
    // cut short
    try testing.expect(!try effects.decode(testing.allocator, &out, base, &.{ 0xe8, 0x10 }));
}
