//! The traps put in a target behind a gdb server. They stay between two
//! runs, and only what changed is sent (`docs/design.md`).

// cspell:ignore gdbremote

const std = @import("std");
const rstd = @import("rstd");

const Allocator = std.mem.Allocator;
const demon = rstd.demon;
const Client = rstd.gdbremote.Client;
const Kind = Client.TrapKind;
const Flags = demon.TrapFlags;

/// One that is there. `kind` is what the server took, a hardware one where
/// it refused one of software.
const Placed = struct {
    vaddr: u64,
    size: u64,
    kind: Kind,
    /// As it was asked for: the kind and the last trap that asked.
    want: Kind,
    id: u64,
    flags: u32,
    /// The byte under one of software.
    under: ?u8 = null,
};

fn kindOf(flags: u32) Kind {
    if (flags & Flags.break_on_read != 0) return if (flags & Flags.break_on_write != 0) .access else .read;
    if (flags & Flags.break_on_write != 0) return .write;
    return if (flags & Flags.break_on_execute != 0) .hardware else .software;
}

fn sizeOf(t: demon.Trap) u64 {
    return switch (kindOf(t.flags)) {
        .software, .hardware => 1,
        .write, .read, .access => @max(t.size, 1),
    };
}

pub const Set = struct {
    list: std.ArrayList(Placed) = .empty,
    /// The addresses no trap could be put at, each said once.
    refused: std.AutoHashMapUnmanaged(u64, void) = .empty,

    pub fn deinit(s: *Set, gpa: Allocator) void {
        s.list.deinit(gpa);
        s.refused.deinit(gpa);
    }

    /// Puts in what `want` has and is not there, and takes out the rest. What
    /// to say of those that were refused, in `arena`.
    pub fn place(s: *Set, gpa: Allocator, arena: Allocator, client: *Client, want: []const demon.Trap) Client.Error!?[]const u8 {
        var i: usize = s.list.items.len;
        while (i > 0) {
            i -= 1;
            const p = s.list.items[i];
            const stays = for (want) |t| {
                if (t.vaddr == p.vaddr and kindOf(t.flags) == p.want and sizeOf(t) == p.size) break true;
            } else false;
            if (!stays) try s.out(client, i);
        }
        var said: std.ArrayList(u8) = .empty;
        for (want) |t| {
            const kind = kindOf(t.flags);
            const size = sizeOf(t);
            const there = for (s.list.items) |*p| {
                if (p.vaddr != t.vaddr or p.want != kind or p.size != size) continue;
                // a trap net's has no ID
                if (t.id != 0) p.id = t.id;
                break true;
            } else false;
            if (there) continue;
            try s.list.ensureUnusedCapacity(gpa, 1);
            var p: Placed = .{ .vaddr = t.vaddr, .size = size, .kind = kind, .want = kind, .id = t.id, .flags = t.flags };
            var under: [1]u8 = undefined;
            if (kind == .software and try client.readMemory(null, t.vaddr, &under) == 1) p.under = under[0];
            if (!try put(client, kind, t.vaddr, size)) {
                p.kind = .hardware;
                p.under = null;
                if (kind != .software or !try put(client, .hardware, t.vaddr, size)) {
                    const seen = try s.refused.getOrPut(gpa, t.vaddr);
                    if (!seen.found_existing) try said.print(arena, "The gdb server puts no breakpoint at 0x{x}\n", .{t.vaddr});
                    continue;
                }
            }
            s.list.appendAssumeCapacity(p);
        }
        return if (said.items.len == 0) null else said.items;
    }

    fn put(client: *Client, kind: Kind, vaddr: u64, size: u64) Client.Error!bool {
        client.trap(kind, true, vaddr, size) catch |err| switch (err) {
            error.Refused, error.Unsupported => return false,
            else => return err,
        };
        return true;
    }

    fn out(s: *Set, client: *Client, i: usize) Client.Error!void {
        const p = s.list.items[i];
        client.trap(p.kind, false, p.vaddr, p.size) catch |err| switch (err) {
            // its memory may be gone
            error.Refused, error.Unsupported => {},
            else => return err,
        };
        _ = s.list.swapRemove(i);
    }

    /// Takes out those in the code at `vaddr`, for a step over it.
    pub fn stepOff(s: *Set, client: *Client, vaddr: u64) void {
        s.takeOutWhere(client, vaddr, 1, true);
    }

    /// Takes out those of software in the `len` bytes at `vaddr`.
    pub fn takeOutOf(s: *Set, client: *Client, vaddr: u64, len: usize) void {
        s.takeOutWhere(client, vaddr, len, false);
    }

    fn takeOutWhere(s: *Set, client: *Client, vaddr: u64, len: u64, hardware: bool) void {
        var i: usize = s.list.items.len;
        while (i > 0) {
            i -= 1;
            const p = s.list.items[i];
            if (p.vaddr -% vaddr >= len) continue;
            if (p.kind == .software or (hardware and p.kind == .hardware)) s.out(client, i) catch return;
        }
    }

    pub fn takeOut(s: *Set, client: *Client) void {
        while (s.list.items.len != 0) s.out(client, s.list.items.len - 1) catch return;
    }

    /// Puts the bytes under the traps back in what was read at `vaddr`: a
    /// server may show those it wrote.
    pub fn hide(s: *const Set, vaddr: u64, bytes: []u8) void {
        for (s.list.items) |p| {
            const at = p.vaddr -% vaddr;
            const byte = p.under orelse continue;
            if (at < bytes.len and bytes[@intCast(at)] == 0xcc) bytes[@intCast(at)] = byte;
        }
    }

    /// The one that watches `vaddr`.
    pub fn watching(s: *const Set, vaddr: u64) ?Placed {
        for (s.list.items) |p| switch (p.kind) {
            .write, .read, .access => if (vaddr -% p.vaddr < p.size) return p,
            .software, .hardware => {},
        };
        return null;
    }

    /// The one that stops at the instruction at `vaddr`, a data breakpoint's
    /// first.
    pub fn inCode(s: *const Set, vaddr: u64) ?Placed {
        var found: ?Placed = null;
        for (s.list.items) |p| switch (p.kind) {
            .software, .hardware => if (p.vaddr == vaddr) {
                if (p.flags != 0) return p;
                found = p;
            },
            .write, .read, .access => {},
        };
        return found;
    }
};
