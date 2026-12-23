//! What the Disassembly tabs keep between frames: the disassemblies made
//! (`debug.disasm.Cache`) and each tab's text as a read-only buffer for
//! the editor, made again when its disassembly changes; a tab not built
//! for `evict_after` frames lets its buffer go.
// cspell:ignore Wyhash

const std = @import("std");
const rstd = @import("rstd");
const debug = @import("../../../debug/__root__.zig");

const Allocator = std.mem.Allocator;
const Buffer = rstd.text.Buffer;
const Cache = debug.disasm.Cache;
const Info = debug.disasm.text.Info;
const Store = @This();

pub const Entry = struct {
    buf: Buffer,
    /// The hash of the text the buffer has.
    hash: u64,
    seen: u64,
};

gpa: Allocator,
cache: Cache,
tabs: std.AutoHashMapUnmanaged(u64, Entry) = .empty,
frame: u64 = 0,
evict_after: u64 = 120,

pub fn init(gpa: Allocator) Store {
    return .{ .gpa = gpa, .cache = .init(gpa) };
}

pub fn deinit(self: *Store) void {
    var it = self.tabs.valueIterator();
    while (it.next()) |e| e.buf.deinit();
    self.tabs.deinit(self.gpa);
    self.cache.deinit();
}

/// Once a frame, at the build `index`: what was not used for a while goes.
pub fn begin(self: *Store, index: u64) void {
    if (index == self.frame) return;
    self.frame = index;
    self.cache.endFrame();
    var it = self.tabs.iterator();
    while (it.next()) |kv| {
        if (index -% kv.value_ptr.seen > self.evict_after) {
            kv.value_ptr.buf.deinit();
            // a removal leaves the other entries where they are
            self.tabs.removeByPtr(kv.key_ptr);
        }
    }
}

/// Tab `id`'s buffer of `info`'s text, and whether it was made again.
pub fn tab(self: *Store, id: u64, info: *const Info) Allocator.Error!struct { entry: *Entry, made: bool } {
    const hash = std.hash.Wyhash.hash(0, info.text);
    const gop = try self.tabs.getOrPut(self.gpa, id);
    const made = !gop.found_existing or gop.value_ptr.hash != hash;
    if (made) {
        const buf = Buffer.initText(self.gpa, info.text) catch |err| {
            if (!gop.found_existing) self.tabs.removeByPtr(gop.key_ptr);
            return err;
        };
        if (gop.found_existing) gop.value_ptr.buf.deinit();
        gop.value_ptr.* = .{ .buf = buf, .hash = hash, .seen = self.frame };
    }
    gop.value_ptr.seen = self.frame;
    return .{ .entry = gop.value_ptr, .made = made };
}
