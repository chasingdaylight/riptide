//! The calls of the line a thread is at, and the trap net of a step into
//! one of them alone (#868), as lldb-dap's `stepInTargets` has them. The
//! step is one over the line whose trap at that call lets it in; RIPTIDE's
//! own, as the RAD Debugger goes into the first.

const std = @import("std");
const rstd = @import("rstd");
const types = @import("types.zig");
const Ctrl = @import("Ctrl.zig");
const lines = @import("lines.zig");
const memory = @import("memory.zig");
const trap_net = @import("trap_net.zig");
const unwind = @import("unwind.zig");
const disasm = @import("../disasm/__root__.zig");

const Allocator = std.mem.Allocator;
const Arch = rstd.arch.Arch;
const artifact = rstd.artifact;
const rdi = rstd.rdi;
const Handle = types.Handle;
const Trap = types.Trap;
const Range = lines.Range;

/// The jumps followed from a call to its function.
const max_jumps = 8;

pub const Call = struct {
    vaddr: u64,
    /// The function it goes to, past the linker's jumps on the way; 0 where
    /// it is known only once the call is made.
    target: u64 = 0,
    /// It goes to `target` through such jumps, always the same.
    jumps: bool = false,
    /// The instruction.
    text: []const u8,
};

pub const Calls = struct {
    /// The memory was read well.
    good_read: bool = false,
    /// The thread is at a line.
    good_line_info: bool = false,
    list: []const Call = &.{},
};

/// The calls `thread` may come to on its line, by their addresses, in
/// `arena`: those before it in the line's part it is in are left out.
pub fn calls(c: *Ctrl, arena: Allocator, thread: Handle) Allocator.Error!Calls {
    const snap = unwind.snapshot(c, arena, thread) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.NoThread => return .{},
    };
    const at: At = .{ .c = c, .arena = arena, .snap = snap, .deadline = c.cache.nowUs() + 100_000 };
    const ip = (try c.regBlock(thread)).rip;
    var access: artifact.Access = .init(c.gpa);
    defer access.close(c.io);
    var out: Calls = .{ .good_read = true };
    const m = snap.moduleFromVaddr(ip) orelse return out;
    if (m.dbgi_key.isZero()) return out;
    const p = try c.di.rdiFromKey(&access, m.dbgi_key, true, 0) orelse return .{};
    const base = m.vaddr_range.min;
    const l = lines.lineFromVoff(p, ip - base) orelse return out;
    if (l.line_num == 0) return out;
    out.good_line_info = true;

    var ranges: std.ArrayList(Range) = .empty;
    try ranges.append(arena, .{ .min = ip, .max = base + l.voff_range.max });
    const procedure = p.firstVoffFromProcedure(p.procedureFromVoff(ip - base));
    for (try lines.rangesOfLine(arena, p, l.file_idx, l.line_num, base)) |r| {
        // the line's code in another function, as of a template
        if (r.contains(ip) or p.firstVoffFromProcedure(p.procedureFromVoff(r.min - base)) != procedure) continue;
        try ranges.append(arena, r);
    }
    std.mem.sort(Range, ranges.items, {}, before);

    var list: std.ArrayList(Call) = .empty;
    for (ranges.items) |r| {
        const s = try memory.slice(c, arena, snap.process, r.min, r.max, true, at.deadline);
        if (s.data.len < r.len() or s.any_byte_bad or s.stale) return .{ .good_line_info = true };
        const flow = try disasm.ctrl_flow.fromCode(arena, .{ .call = true }, false, snap.arch, r.min, s.data);
        for (flow.exit_points) |x| try list.append(arena, try at.call(&access, x, s.data[@intCast(x.vaddr - r.min)..]));
    }
    out.list = list.items;
    return out;
}

fn before(_: void, a: Range, b: Range) bool {
    return a.min < b.min;
}

/// The trap net of a step over `thread`'s line that ends in the function
/// the call at `vaddr` goes to, or, where it does not come to it, after the
/// line; null where the line has no such call.
pub fn netInto(c: *Ctrl, arena: Allocator, thread: Handle, vaddr: u64) Allocator.Error!?types.TrapNet {
    const found = try calls(c, arena, thread);
    if (!found.good_read) return .{};
    const to = for (found.list) |x| {
        if (x.vaddr == vaddr) break x;
    } else return null;
    var net = try trap_net.fromThread(c, arena, .step_over_line, thread, &.{});
    if (!net.good_read) return net;

    var traps: std.ArrayList(Trap) = .empty;
    for (net.traps) |t| if (t.vaddr != vaddr) try traps.append(arena, t);
    // 32-bit code pushes the parameters first; elsewhere the call is that
    // of this frame alone, not of the function called again within it
    const pushes = c.archOf(thread) == .x86;
    if (to.jumps) {
        // to be in the function, with the stack as the call left it
        try traps.append(arena, .{ .flags = .{ .single_step_after_hit = true, .save_stack_pointer_after = true, .ignore_stack_pointer_check = pushes }, .vaddr = vaddr });
        try traps.append(arena, .{ .flags = .{ .end_stepping = true }, .vaddr = to.target });
    } else {
        try traps.append(arena, .{ .flags = .{ .single_step_after_hit = true, .end_stepping = true, .ignore_stack_pointer_check = pushes }, .vaddr = vaddr });
    }
    net.traps = traps.items;
    return net;
}

const At = struct {
    c: *Ctrl,
    arena: Allocator,
    snap: unwind.Snapshot,
    deadline: u64,

    fn call(a: At, access: *artifact.Access, point: disasm.ctrl_flow.Point, code: []const u8) Allocator.Error!Call {
        const inst = try disasm.fromCode(a.arena, a.snap.arch, point.vaddr, code, .intel);
        var out: Call = .{ .vaddr = point.vaddr, .target = point.jump_dest_vaddr, .text = inst.string };
        const direct = out.target != 0;
        if (!direct) out.target = try a.pointedTo(code, 0x15, point.vaddr);
        if (out.target == 0) return out;
        for (0..max_jumps) |_| {
            if (try a.hasLine(access, out.target)) break;
            const next = try a.jumpFrom(out.target);
            if (next == 0) break;
            out.target = next;
            // a pointer may be another once the call is made
            out.jumps = direct;
        }
        return out;
    }

    /// Where the code at `vaddr` jumps at once; 0 where it does not.
    fn jumpFrom(a: At, vaddr: u64) Allocator.Error!u64 {
        var buf: [16]u8 = undefined;
        if (!try memory.read(a.c, a.snap.process, vaddr, &buf, null, a.deadline)) return 0;
        const inst = try disasm.fromCode(a.arena, a.snap.arch, vaddr, &buf, .intel);
        if (!inst.flags.unconditional_jump) return 0;
        return if (inst.dst_vaddr != 0) inst.dst_vaddr else a.pointedTo(&buf, 0x25, vaddr);
    }

    /// The address in the pointer a call or a jump at `vaddr` names by its
    /// own address, as those to other modules do; 0 for any other. `kind`
    /// is the byte after its opcode.
    fn pointedTo(a: At, code: []const u8, kind: u8, vaddr: u64) Allocator.Error!u64 {
        const at = pointerOf(a.snap.arch, code, kind, vaddr) orelse return 0;
        var buf: [8]u8 = @splat(0);
        const size: usize = if (a.snap.arch == .x86) 4 else 8;
        if (!try memory.read(a.c, a.snap.process, at, buf[0..size], null, a.deadline)) return 0;
        return std.mem.readInt(u64, &buf, .little);
    }

    fn hasLine(a: At, access: *artifact.Access, vaddr: u64) Allocator.Error!bool {
        const m = a.snap.moduleFromVaddr(vaddr) orelse return false;
        if (m.dbgi_key.isZero()) return false;
        const p = try a.c.di.rdiFromKey(access, m.dbgi_key, true, 0) orelse return false;
        return lines.lineFromVoff(p, vaddr - m.vaddr_range.min) != null;
    }
};

/// Where the pointer is that `code` at `vaddr` calls or jumps through:
/// `FF`, `kind` and four bytes, a `REX.W` before them or not.
fn pointerOf(arch: Arch, code: []const u8, kind: u8, vaddr: u64) ?u64 {
    const x64 = arch == .x64;
    if (!x64 and arch != .x86) return null;
    const skip: usize = if (x64 and code.len != 0 and code[0] == 0x48) 1 else 0;
    if (code.len < skip + 6 or code[skip] != 0xFF or code[skip + 1] != kind) return null;
    const off = std.mem.readInt(i32, code[skip + 2 ..][0..4], .little);
    if (!x64) return @as(u32, @bitCast(off));
    return vaddr +% (skip + 6) +% @as(u64, @bitCast(@as(i64, off)));
}

test "the pointer a call or a jump goes through" {
    try std.testing.expectEqual(0x1016, pointerOf(.x64, &.{ 0xFF, 0x15, 0x10, 0, 0, 0 }, 0x15, 0x1000));
    try std.testing.expectEqual(0x1006, pointerOf(.x64, &.{ 0x48, 0xFF, 0x25, 0xFF, 0xFF, 0xFF, 0xFF }, 0x25, 0x1000));
    try std.testing.expectEqual(0x40_2000, pointerOf(.x86, &.{ 0xFF, 0x25, 0, 0x20, 0x40, 0 }, 0x25, 0x1000));
    try std.testing.expectEqual(null, pointerOf(.x64, &.{ 0xFF, 0xD0, 0, 0, 0, 0 }, 0x15, 0x1000));
}
