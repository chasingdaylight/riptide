//! What the processor can watch: four places in a process, each of 1, 2, 4
//! or 8 bytes aligned to their size. The traps it cannot are taken out, and
//! it is said once. Not the reference's, which gives the processor the
//! first four and lets it watch what it makes of the others' addresses.

const std = @import("std");
const rstd = @import("rstd");
const resolve = @import("resolve.zig");
const types = @import("types.zig");
const Ctrl = @import("Ctrl.zig");

const Allocator = std.mem.Allocator;
const Trap = rstd.demon.Trap;

/// The debug registers for addresses.
pub const max = 4;

/// Why the processor cannot watch `size` bytes at `vaddr` (0 for one), to
/// follow the place's name; null where it can.
pub fn refusal(arena: Allocator, vaddr: u64, size: u64) Allocator.Error!?[]const u8 {
    switch (size) {
        0, 1 => return null,
        2, 4, 8 => {},
        else => return try arena.print("is {d} bytes; the processor watches 1, 2, 4 or 8", .{size}),
    }
    return if (vaddr % size == 0) null else try arena.print("is at 0x{x}, which is not a multiple of its {d} bytes", .{ vaddr, size });
}

/// Takes the traps out of `traps` that the processor cannot watch.
pub fn keep(c: *Ctrl, arena: Allocator, m: *const types.Msg, traps: *std.ArrayList(Trap)) Allocator.Error!void {
    var i: usize = 0;
    while (i < traps.items.len) {
        const t = traps.items[i];
        const full = "is not watched: the processor watches four places at once";
        const why: ?[]const u8 = if (t.flags == 0)
            null
        else if (try refusal(arena, t.vaddr, t.size)) |r|
            r
        else if (idsBefore(traps.items[0..i], t) < max) null else full;
        if (why) |text| {
            _ = traps.orderedRemove(i);
            const said = try c.refused.getOrPut(c.gpa, t.id);
            if (said.found_existing) continue;
            const bp = resolve.userBpFromTrapId(m.user_bps, t.id);
            const line = if (bp) |b| try arena.print("Breakpoint {d} at {s} {s}\n", .{ b.id, b.vaddr_expr, text }) else try arena.print("The program's breakpoint {s}\n", .{text});
            try c.pushEvents(&.{.{ .kind = .output, .msg_id = m.msg_id, .string = line }});
        } else i += 1;
    }
}

/// The places watched for the process of `t` by those of `list`, but its
/// own: a debug register is an ID's.
fn idsBefore(list: []const Trap, t: Trap) usize {
    var n: usize = 0;
    for (list, 0..) |x, i| {
        if (x.flags == 0 or !x.process.eql(t.process) or x.id == t.id) continue;
        for (list[0..i]) |y| {
            if (y.flags != 0 and y.process.eql(t.process) and y.id == x.id) break;
        } else n += 1;
    }
    return n;
}
