//! A test allocator that looks through the memory it gave out for
//! addresses inside the program itself: of its functions, and of its
//! tables, which begin with such an address in turn. What the interface
//! keeps from one frame to the next must have none that `Frame.bind` does
//! not set (#779): after a reload they would go on calling the old code.
//! The address of a plain constant, as a string's, is left alone, since
//! the old code stays loaded.
//!
//! It looks at words, not at types, so it also sees what a grown list or a
//! reset arena left behind. For Windows, whose image it reads.

const std = @import("std");

const Allocator = std.mem.Allocator;
const coff = std.coff;

const Kept = @This();

child: Allocator,
mutex: std.Io.Mutex = .init,
/// The allocations in use, by address.
live: std.array_hash_map.Auto(usize, Allocation) = .empty,

const depth = 12;
const Allocation = struct { len: usize, trace: [depth]usize = undefined, frames: usize = 0 };

/// A word that is such an address.
pub const Found = struct {
    at: usize,
    value: usize,
    kind: Kind,
    /// The allocation it is in; null for the memory `scan` was given.
    in: ?usize,

    pub const Kind = enum { function, table };
};

/// What `spoil` writes over an address.
pub const mark: usize = 0x5afe_0779_5afe_0779;

pub fn allocator(self: *Kept) Allocator {
    return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
}

pub fn deinit(self: *Kept) void {
    self.live.deinit(self.child);
}

/// The addresses of functions and tables in the allocations in use and in
/// `also`, in `arena`, but for those in `known`.
pub fn scan(self: *Kept, arena: Allocator, also: []const u8, known: []const usize) ![]const Found {
    self.lock();
    defer self.unlock();
    const image: Image = try .init();
    var out: std.ArrayList(Found) = .empty;
    try image.look(arena, &out, @intFromPtr(also.ptr), also.len, null, known);
    var it = self.live.iterator();
    while (it.next()) |e| try image.look(arena, &out, e.key_ptr.*, e.value_ptr.len, e.key_ptr.*, known);
    return out.items;
}

/// Writes `mark` over each of `found`.
pub fn spoil(found: []const Found) void {
    for (found) |f| @as(*usize, @ptrFromInt(f.at)).* = mark;
}

/// Whether `found`, spoiled, was not set since and is still kept.
pub fn isSpoiled(self: *Kept, found: Found) bool {
    self.lock();
    defer self.unlock();
    if (found.in) |start| {
        const a = self.live.getPtr(start) orelse return false;
        if (found.at + 8 > start + a.len) return false;
    }
    return @as(*const usize, @ptrFromInt(found.at)).* == mark;
}

/// Where the allocation `start` was made.
pub fn trace(self: *Kept, start: usize) std.debug.StackTrace {
    const a = self.live.getPtr(start) orelse return .{ .return_addresses = &.{}, .skipped = .none };
    return .{ .return_addresses = a.trace[0..a.frames], .skipped = .unknown };
}

/// The program as it is loaded.
const Image = struct {
    base: usize,
    len: usize,
    sections: []align(1) const coff.SectionHeader,
    /// `.pdata`: every function's first and last address, and its unwind codes.
    functions: []align(1) const [3]u32,

    fn init() !Image {
        const base = @intFromPtr(std.os.windows.peb().ImageBaseAddress);
        const first: [*]const u8 = @ptrFromInt(base);
        const headers: coff.Coff = try .init(first[0..4096], true);
        const len = headers.getOptionalHeader64().size_of_image;
        const all: coff.Coff = try .init(first[0..len], true);
        const pdata = all.getDataDirectories()[@backingInt(coff.IMAGE.DIRECTORY_ENTRY.EXCEPTION)];
        return .{
            .base = base,
            .len = len,
            .sections = all.getSectionHeaders(),
            .functions = std.mem.bytesAsSlice([3]u32, first[pdata.virtual_address..][0 .. pdata.size / 12 * 12]),
        };
    }

    fn has(self: *const Image, address: usize) bool {
        return address >= self.base and address - self.base < self.len;
    }

    fn kindOf(self: *const Image, address: usize) ?Found.Kind {
        if (!self.has(address)) return null;
        for (self.sections) |s| {
            const start = self.base + s.virtual_address;
            if (address < start or address >= start + s.virtual_size) continue;
            // a return address left in memory never set is not a function's
            if (s.flags.MEM_EXECUTE) return if (self.isFunction(@intCast(address - self.base))) .function else null;
            if (address % 8 != 0 or address + 8 > start + s.virtual_size) return null;
            // of a function, or of a name
            return if (self.has(@as(*const usize, @ptrFromInt(address)).*)) .table else null;
        }
        return null;
    }

    fn isFunction(self: *const Image, offset: u32) bool {
        const order = struct {
            fn of(o: u32, f: [3]u32) std.math.Order {
                return std.math.order(o, f[0]);
            }
        }.of;
        return std.sort.binarySearch([3]u32, @alignCast(self.functions), offset, order) != null;
    }

    fn look(self: *const Image, arena: Allocator, out: *std.ArrayList(Found), start: usize, len: usize, in: ?usize, known: []const usize) Allocator.Error!void {
        var at = std.mem.alignForward(usize, start, 8);
        while (at + 8 <= start + len) : (at += 8) {
            const value = @as(*const usize, @ptrFromInt(at)).*;
            // flags that are off, with what was in memory before in the padding after them
            if (value % 0x10000 == 0) continue;
            const kind = self.kindOf(value) orelse continue;
            if (std.mem.findScalar(usize, known, value) != null) continue;
            try out.append(arena, .{ .at = at, .value = value, .kind = kind, .in = in });
        }
    }
};

fn lock(self: *Kept) void {
    self.mutex.lockUncancelable(std.testing.io);
}

fn unlock(self: *Kept) void {
    self.mutex.unlock(std.testing.io);
}

fn of(ctx: *anyopaque) *Kept {
    return @ptrCast(@alignCast(ctx));
}

fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ra: usize) ?[*]u8 {
    const self = of(ctx);
    const p = self.child.rawAlloc(len, alignment, ra) orelse return null;
    var a: Allocation = .{ .len = len };
    a.frames = std.debug.captureCurrentStackTrace(.{ .first_address = ra }, &a.trace).return_addresses.len;
    self.lock();
    defer self.unlock();
    self.live.put(self.child, @intFromPtr(p), a) catch {
        self.child.rawFree(p[0..len], alignment, ra);
        return null;
    };
    return p;
}

/// Never in place, so that each allocation is noted at its size.
fn resize(_: *anyopaque, _: []u8, _: std.mem.Alignment, _: usize, _: usize) bool {
    return false;
}

fn remap(_: *anyopaque, _: []u8, _: std.mem.Alignment, _: usize, _: usize) ?[*]u8 {
    return null;
}

/// Frees also what `child` gave directly, as a test's own file texts.
fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ra: usize) void {
    const self = of(ctx);
    {
        self.lock();
        defer self.unlock();
        _ = self.live.swapRemove(@intFromPtr(memory.ptr));
    }
    self.child.rawFree(memory, alignment, ra);
}
