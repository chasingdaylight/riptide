//! Whether a caller reads what a call returned, from its bytes.

// cspell:ignore xorps

const std = @import("std");
const uses = @import("../uses.zig");

const testing = std.testing;

test "uses: a result read before it is written" {
    // mov [rbp - 4], eax
    try testing.expect(uses.readsResult(.x64, &.{ 0x89, 0x45, 0xfc }, .integer));
    // mov ecx, 1; add ecx, eax
    try testing.expect(uses.readsResult(.x64, &.{ 0xb9, 1, 0, 0, 0, 0x01, 0xc1 }, .integer));
    // movzx ecx, byte ptr [rax]
    try testing.expect(uses.readsResult(.x64, &.{ 0x0f, 0xb6, 0x08 }, .integer));
    // mov [ebp - 4], eax in 32 bits; movsd [rsp], xmm0
    try testing.expect(uses.readsResult(.x86, &.{ 0x89, 0x45, 0xfc }, .integer));
    try testing.expect(uses.readsResult(.x64, &.{ 0xf2, 0x0f, 0x11, 0x04, 0x24 }, .float));
}

test "uses: a result written first, or not read up to a jump" {
    // mov eax, 1; mov [rbp - 4], eax
    try testing.expect(!uses.readsResult(.x64, &.{ 0xb8, 1, 0, 0, 0, 0x89, 0x45, 0xfc }, .integer));
    // xor eax, eax; mov [rbp - 4], eax
    try testing.expect(!uses.readsResult(.x64, &.{ 0x31, 0xc0, 0x89, 0x45, 0xfc }, .integer));
    // xorps xmm0, xmm0
    try testing.expect(!uses.readsResult(.x64, &.{ 0x0f, 0x57, 0xc0 }, .float));
    // nop; ret; mov [rbp - 4], eax
    try testing.expect(!uses.readsResult(.x64, &.{ 0x90, 0xc3, 0x89, 0x45, 0xfc }, .integer));
    // the other register, and no code
    try testing.expect(!uses.readsResult(.x64, &.{ 0x89, 0x45, 0xfc, 0xc3 }, .float));
    try testing.expect(!uses.readsResult(.x64, &.{}, .integer));
}
