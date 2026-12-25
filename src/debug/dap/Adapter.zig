//! A debug adapter, run as a child process (`project.Process`) with its
//! standard input and output piped, as the language servers are: the
//! Debug Adapter Protocol's messages framed by `Content-Length` on them
//! (`rstd.dap`), read on the process's thread and handled by the thread
//! that calls `poll`, which gives what each means. The adapter's requests
//! of the client are answered as `rstd.dap.Client` answers them; what it
//! writes to standard error is kept in `log`.

const std = @import("std");
const dap = @import("rstd").dap;
const Process = @import("../../project/Process.zig");

const Allocator = std.mem.Allocator;
const Io = std.Io;

const Adapter = @This();

/// The most of `log` kept; past it, its older half is dropped.
pub const max_log = 256 << 10;

gpa: Allocator,
io: Io,
process: *Process,
client: dap.Client,
reader: dap.base.Reader = .{},
output: std.ArrayList(u8) = .empty,
/// What the adapter wrote to standard error, and its messages passed over.
log: std.ArrayList(u8) = .empty,
/// It wrote something to standard output.
heard: bool = false,
/// How the process ended, once it has.
end: ?Process.End = null,
/// The name of the error that kept its output from being read, which ended it.
broken: ?[]const u8 = null,

/// Starts `argv` in the folder `cwd`.
pub fn start(gpa: Allocator, io: Io, argv: []const []const u8, cwd: []const u8, options: Process.Options) (Allocator.Error || std.Thread.SpawnError)!*Adapter {
    var o = options;
    o.cwd = cwd;
    o.input = true;
    o.split_errors = true;
    const self = try gpa.create(Adapter);
    errdefer gpa.destroy(self);
    self.* = .{ .gpa = gpa, .io = io, .process = try Process.start(gpa, io, argv, o), .client = .init(gpa) };
    return self;
}

/// Ends the process if it still runs, and frees it all.
pub fn finish(self: *Adapter) void {
    self.process.finish();
    const gpa = self.gpa;
    self.client.deinit();
    self.reader.deinit(gpa);
    self.output.deinit(gpa);
    self.log.deinit(gpa);
    gpa.destroy(self);
}

/// Writes the body `body`, which it frees, to the adapter.
pub fn send(self: *Adapter, body: []u8) Allocator.Error!void {
    defer self.gpa.free(body);
    if (self.end != null) return;
    const framed = try dap.base.frame(self.gpa, body);
    defer self.gpa.free(framed);
    try self.process.write(framed);
}

/// The last line it wrote to standard error that is not empty, no more
/// than its first `limit` bytes; empty where there is none.
pub fn lastWords(self: *const Adapter, limit: usize) []const u8 {
    const text = std.mem.trimEnd(u8, self.log.items, " \t\r\n");
    const from = if (std.mem.findScalarLast(u8, text, '\n')) |i| i + 1 else 0;
    const line = std.mem.trim(u8, text[from..], " \t\r");
    var n = @min(line.len, limit);
    // not in the middle of a character
    while (n < line.len and n > 0 and line[n] & 0xc0 == 0x80) n -= 1;
    return line[0..n];
}

/// What the adapter sent since the last call, its strings in `arena`;
/// the replies it asks for are written back.
pub fn poll(self: *Adapter, arena: Allocator) Allocator.Error![]const dap.Client.Event {
    try self.process.takeErrors(self.gpa, &self.log);
    self.output.clearRetainingCapacity();
    const end = try self.process.take(self.gpa, &self.output);
    if (self.output.items.len != 0) self.heard = true;
    var out: std.ArrayList(dap.Client.Event) = .empty;
    if (self.broken == null) {
        try self.reader.feed(self.gpa, self.output.items);
        while (true) {
            // what is not framed cannot be read past: the adapter is ended
            const body = (self.reader.next() catch |err| {
                self.broken = @errorName(err);
                self.process.stop();
                break;
            }) orelse break;
            const ev = try self.client.handle(arena, try arena.dupe(u8, body));
            switch (ev) {
                .none => {},
                .reply => |r| try self.send(try self.gpa.dupe(u8, r)),
                else => try out.append(arena, ev),
            }
        }
    }
    if (end) |e| {
        self.end = e;
        // what it wrote last, as it says why it ended
        try self.process.takeErrors(self.gpa, &self.log);
    }
    if (self.log.items.len > max_log) {
        const keep = self.log.items[self.log.items.len - max_log / 2 ..];
        @memmove(self.log.items[0..keep.len], keep);
        self.log.shrinkRetainingCapacity(keep.len);
    }
    return out.items;
}
