//! Known byte sequences decoded: their text, size, kind and target.

const std = @import("std");
const disasm = @import("../__root__.zig");

const testing = std.testing;
const InstFlags = disasm.InstFlags;

const base: u64 = 0x1_4000_1000;

fn decode(a: std.mem.Allocator, bytes: []const u8) !disasm.Inst {
    return disasm.fromCode(a, .x64, base, bytes, .intel);
}

fn expectInst(bytes: []const u8, text: []const u8, flags: InstFlags) !disasm.Inst {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const inst = try decode(arena.allocator(), bytes);
    try testing.expectEqualStrings(text, inst.string);
    try testing.expectEqual(@as(u32, @intCast(bytes.len)), inst.size);
    try testing.expectEqual(flags.bits(), inst.flags.bits());
    var copy = inst;
    copy.string = "";
    return copy;
}

test "instructions: text, size and kind" {
    _ = try expectInst(&.{0x55}, "push rbp", .{ .changes_stack_pointer = true });
    _ = try expectInst(&.{0xc3}, "ret", .{ .@"return" = true });
    _ = try expectInst(&.{ 0x48, 0x89, 0xe5 }, "mov rbp, rsp", .{ .non_flow = true });
    _ = try expectInst(&.{ 0x48, 0x83, 0xec, 0x20 }, "sub rsp, 0x20", .{ .changes_stack_pointer = true, .non_flow = true });
    _ = try expectInst(&.{ 0x48, 0x29, 0xc4 }, "sub rsp, rax", .{ .changes_stack_pointer = true, .changes_stack_pointer_variably = true, .non_flow = true });
    _ = try expectInst(&.{ 0xf3, 0xa4 }, "rep movsb", .{ .repeats = true, .non_flow = true });
    _ = try expectInst(&.{0x90}, "nop", .{ .non_flow = true });
}

test "instructions: the targets of calls, jumps and branches" {
    const call = try expectInst(&.{ 0xe8, 0x10, 0x00, 0x00, 0x00 }, "call 0x0000000140001015", .{ .call = true });
    try testing.expectEqual(base + 5 + 0x10, call.dst_vaddr);
    const jmp = try expectInst(&.{ 0xeb, 0xfe }, "jmp 0x0000000140001000", .{ .unconditional_jump = true });
    try testing.expectEqual(base, jmp.dst_vaddr);
    const jz = try expectInst(&.{ 0x74, 0x05 }, "jz 0x0000000140001007", .{ .branch = true });
    try testing.expectEqual(base + 7, jz.dst_vaddr);
    // through memory: no target known
    const indirect = try expectInst(&.{ 0xff, 0x15, 0x00, 0x10, 0x00, 0x00 }, "call [0x0000000140002006]", .{ .call = true });
    try testing.expectEqual(@as(u64, 0), indirect.dst_vaddr);
}

test "instructions: what they write and read" {
    // mov [rbp-8], rax: rbp written at -8
    const store = try expectInst(&.{ 0x48, 0x89, 0x45, 0xf8 }, "mov [rbp-0x08], rax", .{ .non_flow = true });
    try testing.expectEqual(@as(u8, @backingInt(@import("rstd").arch.x64.RegCode.rbp)), store.dst_reg_code);
    try testing.expectEqual(@as(i64, -8), store.dst_reg_off);
}

test "instructions: bytes that do not decode, and AT&T syntax" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const none = try decode(arena.allocator(), &.{0x0f});
    try testing.expectEqual(@as(u32, 0), none.size);
    const empty = try decode(arena.allocator(), &.{});
    try testing.expectEqual(@as(u32, 0), empty.size);
    const att = try disasm.fromCode(arena.allocator(), .x64, base, &.{ 0x48, 0x89, 0xe5 }, .att);
    try testing.expectEqualStrings("mov %rsp, %rbp", att.string);
    const arm = try disasm.fromCode(arena.allocator(), .arm64, base, &.{0x90}, .intel);
    try testing.expectEqual(@as(u32, 0), arm.size);
}

test "control flow: the exit points of a run of code" {
    // push rbp; call +0; jz +2; nop; nop; ret
    const code = [_]u8{ 0x55, 0xe8, 0x00, 0x00, 0x00, 0x00, 0x74, 0x02, 0x90, 0x90, 0xc3 };
    const mask: InstFlags = .{ .call = true, .branch = true, .unconditional_jump = true, .@"return" = true };
    const info = try disasm.ctrl_flow.fromCode(testing.allocator, mask, false, .x64, base, &code);
    defer testing.allocator.free(info.exit_points);
    try testing.expectEqual(@as(u64, code.len), info.total_size);
    try testing.expectEqual(@as(usize, 3), info.exit_points.len);
    try testing.expectEqual(base + 1, info.exit_points[0].vaddr);
    try testing.expectEqual(base + 6, info.exit_points[0].jump_dest_vaddr);
    try testing.expect(info.exit_points[1].inst_flags.branch);
    try testing.expectEqual(base + 10, info.exit_points[1].jump_dest_vaddr);
    try testing.expect(info.exit_points[2].inst_flags.@"return");
    // the last instruction, whatever it is, where asked
    const tail = try disasm.ctrl_flow.fromCode(testing.allocator, .{ .call = true }, true, .x64, base, code[0..9]);
    defer testing.allocator.free(tail.exit_points);
    try testing.expectEqual(@as(usize, 2), tail.exit_points.len);
    try testing.expectEqual(base + 8, tail.exit_points[1].vaddr);
}

test "text: lines and their code offsets" {
    const code = [_]u8{ 0x55, 0x48, 0x89, 0xe5, 0xc3 };
    var info = try disasm.text.fromCode(testing.allocator, .{ .vaddr = base, .style_flags = .{ .addresses = true, .code_bytes = true } }, &code, .{});
    defer info.deinit(testing.allocator);
    try testing.expectEqual(@as(usize, 3), info.lines.len);
    // the bytes are padded to eight columns of three
    try testing.expectEqualStrings("0x0000000140001000  {55}" ++ ("     " ++ "     " ++ "     " ++ "     " ++ "   ") ++ "push rbp", info.lineText(0));
    try testing.expectEqualStrings("0x0000000140001001  {48 89 e5}" ++ ("     " ++ "     " ++ "     " ++ "  ") ++ "mov rbp, rsp", info.lineText(1));
    try testing.expectEqual(@as(usize, 1), info.idxFromCodeOff(2));
    try testing.expectEqual(@as(u64, 4), info.codeOffFromIdx(2));
    try testing.expectEqual(@as(u64, 0), info.codeOffFromIdx(9));
    try testing.expect(std.mem.endsWith(u8, info.text, "ret"));
}

test "instructions: 32-bit code" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // the REX prefix of 64-bit code is an instruction there
    const push = try disasm.fromCode(a, .x86, 0x401000, &.{0x55}, .intel);
    try testing.expectEqualStrings("push ebp", push.string);
    const dec = try disasm.fromCode(a, .x86, 0x401001, &.{ 0x48, 0x89, 0xe5 }, .intel);
    try testing.expectEqualStrings("dec eax", dec.string);
    try testing.expectEqual(1, dec.size);
    const call = try disasm.fromCode(a, .x86, 0x401000, &.{ 0xe8, 0xfb, 0xff, 0xff, 0xff }, .intel);
    try testing.expectEqualStrings("call 0x00401000", call.string);
    try testing.expectEqual(0x401000, call.dst_vaddr);
    const none = try disasm.fromCode(a, .arm64, 0x401000, &.{0x55}, .intel);
    try testing.expectEqual(0, none.size);
}
