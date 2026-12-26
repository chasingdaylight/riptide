//! A crash dump as the engine's store reads it: a program's (`rstd.minidump`)
//! or a machine's, whose one process is the kernel and whose threads are the
//! processors (`rstd.kerneldump`; #767). Not the reference's, which opens
//! those of programs only.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("../types.zig");

const Allocator = std.mem.Allocator;
const Range = rstd.demon.Range;
const RegBlock = rstd.arch.x64.RegBlock;
const minidump = rstd.minidump;
const kerneldump = rstd.kerneldump;
const Dump = @This();

pub const Module = minidump.Dump.Module;
pub const Error = minidump.Dump.Error || kerneldump.Dump.Error;

of: union(enum) { program: minidump.Dump, kernel: kerneldump.Dump },
modules: []const Module,
/// How many threads it has.
threads: usize,

pub fn init(gpa: Allocator, data: []const u8) Error!Dump {
    if (kerneldump.Dump.is(data)) {
        const d: kerneldump.Dump = try .init(gpa, data);
        return .{ .of = .{ .kernel = d }, .modules = d.modules, .threads = d.processors.len };
    }
    const d: minidump.Dump = try .init(gpa, data);
    return .{ .of = .{ .program = d }, .modules = d.modules, .threads = d.threads.len };
}

pub fn deinit(d: *Dump, gpa: Allocator) void {
    switch (d.of) {
        inline else => |*x| x.deinit(gpa),
    }
}

pub fn isKernel(d: *const Dump) bool {
    return d.of == .kernel;
}

/// What the program's code is for.
pub fn programArch(d: *const Dump) rstd.arch.Arch {
    return switch (d.of) {
        .program => |*p| p.programArch(),
        .kernel => .x64,
    };
}

/// The ID of thread `i`; a processor's is its number.
pub fn threadId(d: *const Dump, i: usize) u32 {
    return switch (d.of) {
        .program => |*p| p.threads[i].id,
        .kernel => |*k| k.processors[i].number orelse 0,
    };
}

/// Its name, in `arena` or the dump's; empty where it has none.
pub fn threadName(d: *const Dump, arena: Allocator, i: usize) Allocator.Error![]const u8 {
    return switch (d.of) {
        .program => |*p| p.threads[i].name,
        .kernel => |*k| if (k.processors[i].number) |n| arena.print("Processor {d}", .{n}) else "The bug check's processor",
    };
}

/// The registers of thread `i`; for one an exception or a bug check stopped,
/// those it had then.
pub fn regs(d: *const Dump, i: usize) ?RegBlock {
    return switch (d.of) {
        .program => |*p| p.threadRegisters(&p.threads[i]),
        .kernel => |*k| kerneldump.Dump.registers(&k.processors[i]),
    };
}

/// The information block that the program's own code has of thread `i`; 0 for
/// none.
pub fn threadBlock(d: *const Dump, i: usize) u64 {
    return switch (d.of) {
        .program => |*p| p.threadBlock(&p.threads[i]),
        .kernel => 0,
    };
}

/// The end of the stack of thread `i`, null where its information block says
/// it.
pub fn stackEnd(d: *const Dump, i: usize) ?u64 {
    return switch (d.of) {
        .program => |*p| blk: {
            const t = &p.threads[i];
            // a stack in use is of the 64-bit code around a 32-bit program
            break :blk if (p.threadBlock(t) == t.teb) t.stack.max else null;
        },
        .kernel => |*k| k.processors[i].stack.max,
    };
}

/// Reads `dst.len` bytes at `vaddr`, stopping at the first byte the dump
/// does not have; the count read.
pub fn read(d: *const Dump, vaddr: u64, dst: []u8) u64 {
    return switch (d.of) {
        .program => |*p| p.read(vaddr, dst),
        .kernel => |*k| k.space.read(vaddr, dst),
    };
}

/// The first bytes at or past `vaddr` that the dump has in one piece, or a
/// part of them; null past the last.
pub fn nextRange(d: *const Dump, vaddr: u64) ?Range {
    const r = switch (d.of) {
        .program => |*p| p.nextRange(vaddr),
        .kernel => |*k| k.space.nextRange(vaddr),
    } orelse return null;
    return .{ .min = r.min, .max = r.max };
}

/// The first address past `vaddr`, which does not read, that may: found
/// without a walk of the page tables, whose next page may be far.
pub fn nextToTry(d: *const Dump, vaddr: u64) u64 {
    const none = std.math.maxInt(u64);
    const tables = switch (d.of) {
        .program => false,
        .kernel => |*k| k.space.memory == .tables,
    };
    if (!tables) return if (d.nextRange(vaddr)) |r| r.min else none;
    const page = kerneldump.format.page_size;
    return std.mem.alignBackward(u64, vaddr, page) +| page;
}

/// What the bug check says, in `arena`: its number, its name and what it
/// gives; empty for no bug check.
pub fn bugCheck(d: *const Dump, arena: Allocator) Allocator.Error![]const u8 {
    const k = switch (d.of) {
        .program => return "",
        .kernel => |*k| k,
    };
    const b = &k.bug_check;
    if (b.code == 0) return "";
    const name = kerneldump.bugcheck.name(b.code);
    const p = &b.parameters;
    return arena.print("{s} 0x{x}{s}{s}{s} with 0x{x}, 0x{x}, 0x{x}, 0x{x}", .{
        if (k.isLive()) "Live dump of a machine that went on:" else "Stopped by bug check",
        b.code,
        if (name.len != 0) " (" else "",
        name,
        if (name.len != 0) ")" else "",
        p[0],
        p[1],
        p[2],
        p[3],
    });
}
