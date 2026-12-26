//! The reader and writer of a connection's stream. Their types hold errors,
//! whose numbers are each compilation's own, so that the interface, which
//! reaches the engine, is not to look into them (#785).

const std = @import("std");

const Allocator = std.mem.Allocator;
const Io = std.Io;
const Stream = Io.net.Stream;

pub const Wire = opaque {
    const Parts = struct {
        in_buf: [4096]u8 = undefined,
        out_buf: [4096]u8 = undefined,
        in: Stream.Reader = undefined,
        out: Stream.Writer = undefined,
    };

    /// `stream` stays the caller's, to be closed.
    pub fn create(gpa: Allocator, io: Io, stream: Stream) Allocator.Error!*Wire {
        const p = try gpa.create(Parts);
        p.* = .{};
        p.in = stream.reader(io, &p.in_buf);
        p.out = stream.writer(io, &p.out_buf);
        return @ptrCast(p);
    }

    pub fn destroy(w: *Wire, gpa: Allocator) void {
        gpa.destroy(w.parts());
    }

    pub fn reader(w: *Wire) *Io.Reader {
        return &w.parts().in.interface;
    }

    pub fn writer(w: *Wire) *Io.Writer {
        return &w.parts().out.interface;
    }

    fn parts(w: *Wire) *Parts {
        return @ptrCast(@alignCast(w));
    }
};
