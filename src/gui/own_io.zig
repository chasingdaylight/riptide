//! The interface's own `std.Io` where it is a DLL (#785): the functions of
//! an `Io` return errors, whose numbers are the compilation's that made it.
//! Each build that is gone over to makes one; the older stay until the end,
//! as threads that its code started may still use them.

const std = @import("std");

const Allocator = std.mem.Allocator;

/// The `Io`s made, the newest first. Its type is not to be looked into: the
/// standard library's holds errors.
pub const Kept = opaque {};

const Node = struct {
    threaded: std.Io.Threaded,
    before: ?*Kept,
};

/// Makes an `Io` and puts it before those of `kept`.
pub fn make(gpa: Allocator, kept: *?*Kept) Allocator.Error!std.Io {
    const node = try gpa.create(Node);
    node.* = .{ .threaded = .init(gpa, .{ .environ = .{ .block = .global } }), .before = kept.* };
    kept.* = @ptrCast(node);
    return node.threaded.io();
}

/// Ends them all; nothing uses them any more.
pub fn end(gpa: Allocator, kept: ?*Kept) void {
    var next = kept;
    while (next) |k| {
        const node: *Node = @ptrCast(@alignCast(k));
        next = node.before;
        node.threaded.deinit();
        gpa.destroy(node);
    }
}
